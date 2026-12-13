defmodule Jidoka.Inference.BoundRequestTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Inference

  test "owner selection survives restart, rotates in place and stops both entry points after revocation" do
    owner = create_test_owner!()
    start_supervised!(Jidoka.Jido)
    start_supervised!(Jidoka.Runtime.headless_task_child())
    configure(:req, :default_options, Keyword.put(Req.default_options(), :plug, __MODULE__))

    agent = "saved-account"
    template = %{"id" => "fixture/ai-session", "vsn" => 1}
    doc = JidokaTest.DefinitionFixtures.document(agent, "Saved", template)
    assert {:ok, _} = Jidoka.create_agent(doc)
    attrs = %{"name" => "Research", "model" => "openai:gpt-5-mini", "api_key" => "fixture-first"}
    assert {:ok, %{id: id} = account} = Jidoka.create_inference_connection(owner, attrs)
    assert Map.keys(account) |> Enum.sort() == [:id, :model, :name]
    assert {:ok, [^account]} = Jidoka.inference_connections(owner)

    assert [[encrypted]] =
             Repo.query!("SELECT encrypted_api_key FROM jidoka_inference_connections").rows

    assert :binary.match(encrypted, "fixture-first") == :nomatch

    fields = %{"inference_connection_id" => id}

    assert {:ok, %{stream_version: 2, document: ^doc} = bound} =
             Jidoka.revise_agent_fields(owner, agent, 1, fields)

    assert {:ok, ^bound} = Jidoka.revise_agent_fields(owner, agent, 1, fields)

    assert {:ok, %{fields: %{"inference_connection_id" => ^id}}} =
             Jidoka.agent_editor(owner, agent)

    assert {:error, :inference_connection_denied} =
             Jidoka.revise_agent(agent, doc, expected_stream_version: 2)

    assert {:error, :inference_connection_denied} =
             Jidoka.revise_agent_fields(owner, agent, 2, %{"model" => "openai:gpt-4o"})

    assert {:error, {:agent_stream_conflict, 2}} =
             Jidoka.revise_agent_fields(owner, agent, 1, %{"inference_connection_id" => ""})

    assert {:ok, ^account} = Jidoka.rotate_inference_connection(owner, id, "fixture-work")
    restart_jido!()
    assert {:ok, %{definition_version: 1}} = Jidoka.activate_agent(agent, definition_version: 1)

    signal =
      Jido.Signal.new!("jido.ai.request", %{input: "hi", stream: false}, source: "/fixture")

    assert {:ok, _} = Jidoka.Runtime.run_turn(agent, Jido.Session.new(), signal)
    assert {:ok, %{definition_version: 2}} = Jidoka.agent_runtime_status(agent)
    assert {:ok, %{"output" => "buffered"}} = Jidoka.run(agent, "hi")
    assert {:ok, records} = Inference.list_usage()
    assert [^id, ^id] = Enum.map(records, & &1.connection_id)
    refute inspect(records) =~ "fixture-work"
    assert :ok = Jidoka.revoke_inference_connection(owner, id)
    assert {:ok, []} = Jidoka.inference_connections(owner)
    assert {:ok, replacement} = Jidoka.create_inference_connection(owner, attrs)
    assert replacement.id != id
    assert {:error, :inference_connection_unavailable} = Jidoka.run(agent, "again")

    assert {:error, :inference_connection_unavailable} =
             Jidoka.Runtime.run_turn(agent, Jido.Session.new(), signal)

    assert {:ok, %{stream_version: 3} = direct} =
             Jidoka.revise_agent_fields(owner, agent, 2, %{"inference_connection_id" => ""})

    refute Map.has_key?(direct, :inference_connection_id)

    assert {:ok, %{stream_version: 4, inference_connection_id: ^id}} =
             Jidoka.restore_agent(agent, 2, expected_stream_version: 3)

    assert {:error, :inference_connection_unavailable} = Jidoka.run(agent, "restored")
  end

  test "ReqLLM sends the bound key and attributes both buffered and streaming responses" do
    start_supervised!(Jidoka.Jido)
    start_supervised!(Jidoka.Runtime.headless_task_child())
    JidokaTest.InferenceStream.install_connections!()

    for agent <- ["ai-session", "personal-agent"] do
      template = %{"id" => "fixture/ai-session", "vsn" => 1}
      doc = JidokaTest.DefinitionFixtures.document(agent, "Inference test", template)
      assert {:ok, _} = Jidoka.create_agent(doc)
    end

    listener =
      start_supervised!(
        {Bandit, plug: __MODULE__, ip: {127, 0, 0, 1}, port: 0, startup_log: false}
      )

    {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(listener)
    configure(:jidoka, __MODULE__, port)
    configure(:req_llm, :finch_request_adapter, __MODULE__)
    configure(:req, :default_options, Keyword.put(Req.default_options(), :plug, __MODULE__))

    assert {:ok, %{"output" => "buffered"}} = Jidoka.run("ai-session", "hi")
    signal = Jido.Signal.new!("jido.ai.request", %{input: "hi", stream: true}, source: "/fixture")
    assert {:ok, %{"output" => "streamed"}} = Jidoka.run("personal-agent", signal)

    assert {:ok, records} = Inference.list_usage()

    assert Enum.sort(
             Enum.map(records, &{&1.connection_id, &1.connection_version, &1.total_tokens})
           ) ==
             [{"personal", 2, 3}, {"work", 1, 3}]
  end

  defp configure(app, name, value) do
    old = Application.fetch_env(app, name)

    on_exit(fn ->
      case old do
        {:ok, original} -> Application.put_env(app, name, original)
        :error -> Application.delete_env(app, name)
      end
    end)

    Application.put_env(app, name, value)
  end

  # ReqLLM uses Finch directly for streams. Redirect the finished request to loopback.
  def call(%Finch.Request{} = request) do
    port = Application.fetch_env!(:jidoka, __MODULE__)
    %{request | scheme: :http, host: "127.0.0.1", port: port}
  end

  def init(opts), do: opts

  def call(conn, _opts) do
    {:ok, body, conn} = Plug.Conn.read_body(conn)
    refute body =~ "fixture-"
    [auth] = Plug.Conn.get_req_header(conn, "authorization")
    assert conn.request_path == "/v1/responses"

    if Jason.decode!(body)["stream"] do
      assert auth == "Bearer fixture-personal"

      events = [
        %{
          type: "response.output_text.delta",
          delta: "streamed",
          output_index: 0,
          content_index: 0
        },
        %{type: "response.completed", response: response("streamed")}
      ]

      conn
      |> Plug.Conn.put_resp_content_type("text/event-stream")
      |> Plug.Conn.send_resp(
        200,
        Enum.map(events, &"event: #{&1.type}\ndata: #{Jason.encode!(&1)}\n\n")
      )
    else
      assert auth == "Bearer fixture-work"
      Req.Test.json(conn, response("buffered"))
    end
  end

  defp response(text) do
    %{
      id: "resp_local",
      object: "response",
      model: "gpt-5-mini",
      status: "completed",
      output: [
        %{type: "message", role: "assistant", content: [%{type: "output_text", text: text}]}
      ],
      usage: %{input_tokens: 2, output_tokens: 1, total_tokens: 3}
    }
  end
end
