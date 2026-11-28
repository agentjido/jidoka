defmodule JidokaWeb.A2ATest do
  use JidokaWeb.ConnCase, async: false

  alias Jido.Signal
  alias JidokaTest.DefinitionFixtures

  @moduletag authenticated: false
  @agent "a2a-test-agent"
  @path "/api/a2a/" <> @agent
  @token String.duplicate("a", 32)
  @other_token String.duplicate("b", 32)

  setup do
    document =
      DefinitionFixtures.document(@agent, "A2A Test Agent", %{
        "id" => "fixture/ai-session",
        "vsn" => 1
      })

    assert {:ok, _revision} = JidokaLink.agents({:create_document, document})

    previous = Application.fetch_env!(:jidoka, :link_clients)
    on_exit(fn -> Application.put_env(:jidoka, :link_clients, previous) end)

    grants = Map.new(~w(chat.start chat.prompt chat.turn chat.cancel), &{&1, [@agent]})

    Application.put_env(:jidoka, :link_clients, [
      %{"id" => "a2a-client", "token" => @token, "grants" => grants},
      %{"id" => "a2a-other", "token" => @other_token, "grants" => grants}
    ])

    :ok
  end

  test "requires authentication and publishes the Agent Card for the granted Agent" do
    card_path = @path <> "/.well-known/agent-card.json"
    assert response(get(build_conn(), card_path), 401) == ""

    assert %{
             "name" => @agent,
             "supportedInterfaces" => [
               %{"protocolBinding" => "JSONRPC", "protocolVersion" => "1.0", "url" => url}
             ],
             "capabilities" => %{"streaming" => false, "pushNotifications" => false}
           } = @token |> connection() |> get(card_path) |> json_response(200)

    assert URI.parse(url).path == @path
  end

  test "an owner-issued A2A credential can send, read and cancel a task" do
    {:ok, owner} = Jidoka.Accounts.claim_local_owner("Owner", "owner@jidoka.test")
    scope = JidokaLink.authentication({:scope, owner})

    input = %{
      "label" => "A2A fixture",
      "transport" => "a2a",
      "grants" => Map.new(~w(chat.start chat.prompt chat.turn chat.cancel), &{&1, [@agent]})
    }

    assert {:ok, credential} = JidokaLink.authentication({:issue_link_credential, scope, input})
    card_path = @path <> "/.well-known/agent-card.json"

    assert %{"name" => @agent} =
             credential.token |> connection() |> get(card_path) |> json_response(200)

    params = %{
      "message" => message("managed-a2a"),
      "configuration" => %{"returnImmediately" => true}
    }

    assert %{"result" => %{"task" => %{"id" => id}}} =
             rpc("SendMessage", params, credential.token)

    assert %{"result" => %{"id" => ^id}} = rpc("GetTask", %{"id" => id}, credential.token)
    assert %{"error" => %{"code" => -32_001}} = rpc("GetTask", %{"id" => id}, @other_token)

    assert %{"result" => %{"status" => %{"state" => "TASK_STATE_CANCELED"}}} =
             rpc("CancelTask", %{"id" => id}, credential.token)

    assert :ok = JidokaLink.authentication({:revoke_link_credential, scope, credential.id})
    assert credential.token |> connection() |> get(card_path) |> response(401) == ""
  end

  test "retries an initial message, cancels its task and reads it from a new request" do
    params = %{
      "message" => message("retry-a2a"),
      "configuration" => %{"returnImmediately" => true}
    }

    assert %{
             "result" => %{
               "task" => %{
                 "id" => id,
                 "contextId" => context,
                 "status" => %{"state" => "TASK_STATE_SUBMITTED"}
               }
             }
           } = rpc("SendMessage", params)

    assert %{"result" => %{"task" => %{"id" => ^id, "contextId" => ^context}}} =
             rpc("SendMessage", params)

    assert %{"result" => %{"id" => ^id, "status" => %{"state" => "TASK_STATE_CANCELED"}}} =
             rpc("CancelTask", %{"id" => id})

    assert %{"result" => %{"id" => ^id, "status" => %{"state" => "TASK_STATE_CANCELED"}}} =
             rpc("GetTask", %{"id" => id})

    assert %{
             "result" => %{
               "task" => %{"id" => ^id, "status" => %{"state" => "TASK_STATE_CANCELED"}}
             }
           } = rpc("SendMessage", Map.delete(params, "configuration"))

    assert %{"error" => %{"code" => -32_001}} = rpc("GetTask", %{"id" => id}, @other_token)

    next = Map.put(params, "message", Map.put(message("next-a2a"), "contextId", context))

    assert %{"result" => %{"task" => %{"id" => next_id, "contextId" => ^context}}} =
             rpc("SendMessage", next)

    assert next_id != id
  end

  test "rejects unsupported output modes and push updates" do
    message = message("unsupported-a2a")

    assert %{"error" => %{"code" => -32_005}} =
             rpc("SendMessage", %{
               "message" => message,
               "configuration" => %{"acceptedOutputModes" => ["image/png"]}
             })

    assert %{"error" => %{"code" => -32_003}} =
             rpc("SendMessage", %{
               "message" => message,
               "configuration" => %{"taskPushNotificationConfig" => %{}}
             })
  end

  test "a send without the turn read grant leaves no room or turn behind" do
    [client, other] = Application.fetch_env!(:jidoka, :link_clients)
    client = update_in(client["grants"], &Map.delete(&1, "chat.turn"))
    Application.put_env(:jidoka, :link_clients, [client, other])

    assert %{"error" => %{"code" => -32_001}} =
             rpc("SendMessage", %{"message" => message("send-without-read")})

    assert {:ok, %{rooms: []}} = JidokaLink.chat({:list, {:agent, "a2a-client"}, []})
  end

  test "blocking send waits for a turn event and returns the saved text artifact" do
    test = self()
    middleware = Application.fetch_env!(:jidoka, :link_middleware)

    Application.put_env(:jidoka, :a2a_test_observer, test)
    Application.put_env(:jidoka, :link_middleware, [__MODULE__ | middleware])

    on_exit(fn ->
      Application.delete_env(:jidoka, :a2a_test_observer)
      Application.put_env(:jidoka, :link_middleware, middleware)
    end)

    Mimic.set_mimic_global()

    Mimic.stub(ReqLLM, :generate_text, fn model, context, _options ->
      send(test, {:model_started, self()})

      receive do
        :finish_turn -> :ok
      end

      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant("The A2A reply")
       }}
    end)

    Jidoka.StorageCase.start_chat_runtime!()
    tasks = start_supervised!(Task.Supervisor)

    send_message =
      Task.Supervisor.async_nolink(tasks, fn ->
        rpc("SendMessage", %{"message" => message("complete-a2a")})
      end)

    assert_receive {:turn_read, "pending"}, 5_000
    assert_receive {:model_started, worker}, 5_000
    send(worker, :finish_turn)
    assert_receive :turn_changed, 5_000

    assert %{
             "result" => %{
               "task" => %{
                 "id" => id,
                 "status" => %{"state" => "TASK_STATE_COMPLETED"},
                 "artifacts" => [%{"parts" => [%{"text" => "The A2A reply"}]}]
               }
             }
           } = Task.await(send_message)

    assert_received {:turn_read, "completed"}
    refute_received {:turn_read, _status}

    assert %{"error" => %{"code" => -32_002}} = rpc("CancelTask", %{"id" => id})
  end

  def call(:outbound, %Signal{type: "jidoka.link.event.chat.turn.changed"} = signal) do
    send(Application.fetch_env!(:jidoka, :a2a_test_observer), :turn_changed)
    signal
  end

  def call(
        :outbound,
        %Signal{data: %{"result" => %{"turn_id" => _, "status" => status}}} = signal
      ) do
    send(Application.fetch_env!(:jidoka, :a2a_test_observer), {:turn_read, status})
    signal
  end

  def call(_direction, signal), do: signal

  defp message(id),
    do: %{"messageId" => id, "role" => "ROLE_USER", "parts" => [%{"text" => "Please reply"}]}

  defp connection(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp rpc(method, params, token \\ @token) do
    token
    |> connection()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("a2a-version", "1.0")
    |> post(
      @path,
      JSON.encode!(%{"jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params})
    )
    |> json_response(200)
  end
end
