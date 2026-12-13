defmodule Jidoka.Inference.BoundRequestTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Inference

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
