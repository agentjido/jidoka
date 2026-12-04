Code.require_file("link_helper.exs", __DIR__)

defmodule JidokaLinkTest.A2ATest do
  use ExUnit.Case, async: false

  import Mimic, only: [verify_on_exit!: 1]
  import Plug.Conn
  import Plug.Test

  alias JidokaLink.A2A

  import JidokaLinkTest.Helpers

  @moduletag :unit
  @agent "desk"
  @room "room_alpha"
  @turn "reply_beta"
  @task @room <> "." <> @turn
  @token String.duplicate("a", 32)
  @limited_token String.duplicate("b", 32)
  @principal {:agent, "a2a-client"}
  @grants ~w(chat.start chat.prompt chat.turn chat.cancel)

  setup :verify_on_exit!

  setup do
    Mimic.copy(Jidoka)
    Mimic.copy(Jidoka.Accounts)

    put_test_env(:jidoka, :link_clients, [
      client(@token, @grants),
      client(@limited_token, ~w(chat.start chat.prompt)),
      %{"id" => "invalid-config"}
    ])

    :ok
  end

  test "keeps the mount path in the Agent Card and requires a grant for that Agent" do
    conn = conn(:get, "/#{@agent}/.well-known/agent-card.json")
    assert unauthorized = A2A.call(conn, [])
    assert unauthorized.status == 401
    assert get_resp_header(unauthorized, "www-authenticate") == ["Bearer"]

    conn =
      conn
      |> authenticate(@token)
      |> put_private(:phoenix_endpoint, __MODULE__)
      |> Map.put(:script_name, ~w(host api a2a))

    assert card = A2A.call(conn, [])
    assert card.status == 200
    assert get_resp_header(card, "cache-control") == ["no-store"]

    assert %{
             "name" => @agent,
             "supportedInterfaces" => [
               %{
                 "url" => "https://jidoka.example.test/host/api/a2a/desk",
                 "protocolVersion" => "1.0",
                 "protocolBinding" => "JSONRPC"
               }
             ],
             "defaultInputModes" => ["text/plain"],
             "capabilities" => %{"streaming" => false, "pushNotifications" => false}
           } = JSON.decode!(card.resp_body)

    assert A2A.call(%{conn | path_info: ~w(other .well-known agent-card.json)}, []).status == 404
    assert A2A.call(%{conn | method: "DELETE"}, []).status == 404
  end

  test "returns JSON-RPC errors with the request ID and rejects unsupported requests before dispatch" do
    Mimic.reject(Jidoka, :start_chat_conversation, 3)
    Mimic.reject(Jidoka, :prompt_chat, 5)

    for {body, code} <- [
          {request("Unknown", %{}), -32_601},
          {request("SendStreamingMessage", %{}), -32_004},
          {request("SendMessage", %{}), -32_602},
          {request("SendMessage", %{"message" => %{}}), -32_602},
          {request("SendMessage", %{"message" => Map.put(message(), "taskId", @task)}), -32_004},
          {request("SendMessage", %{"message" => Map.put(message(), "parts", [%{"file" => %{}}])}),
           -32_005},
          {request("SendMessage", %{"message" => Map.put(message(), "contextId", "")}), -32_602},
          {request("GetTask", %{"id" => "reply_without_room"}), -32_602},
          {request("GetTask", %{"id" => 123}), -32_602}
        ] do
      assert %{"jsonrpc" => "2.0", "id" => 12, "error" => %{"code" => ^code}} = rpc(body)
    end

    assert %{"id" => nil, "error" => %{"code" => -32_600}} = rpc(%{"method" => "GetTask"})

    assert %{"id" => 12, "error" => %{"code" => -32_009}} =
             rpc(request("GetTask", %{}), version: "2.0")

    assert %{"id" => nil, "error" => %{"code" => -32_009}} = rpc(%{}, version: "2.0")

    assert %{"id" => 12, "error" => %{"code" => -32_001}} =
             rpc(request("SendMessage", %{"message" => message()}), token: @limited_token)
  end

  test "validates requested output modes and push settings before creating a room" do
    Mimic.reject(Jidoka, :start_chat_conversation, 3)

    for {configuration, code} <- [
          {%{"taskPushNotificationConfig" => %{}}, -32_003},
          {%{"acceptedOutputModes" => "text/plain"}, -32_602},
          {%{"acceptedOutputModes" => ["image/png"]}, -32_005},
          {%{"returnImmediately" => "true"}, -32_602},
          {"text/plain", -32_602}
        ] do
      params = %{"message" => message(), "configuration" => configuration}
      assert %{"id" => 12, "error" => %{"code" => ^code}} = rpc(request("SendMessage", params))
    end
  end

  test "uses message identity for retry and maps the saved Turn to the A2A task" do
    Mimic.expect(Jidoka, :start_chat_conversation, fn @principal, @agent, "message-a" ->
      {:ok, %{id: @room}}
    end)

    Mimic.expect(Jidoka, :prompt_chat, 2, fn @principal,
                                             @room,
                                             @agent,
                                             "first\nsecond",
                                             "message-a" ->
      {:ok, @turn}
    end)

    Mimic.expect(Jidoka, :get_chat_turn, 4, fn @principal, @room, @agent, @turn ->
      {:ok, %{id: @turn, status: :pending, message_id: "user-message"}}
    end)

    configuration = %{"returnImmediately" => true, "acceptedOutputModes" => ["text/plain"]}
    params = %{"message" => message(), "configuration" => configuration}

    assert %{"id" => 12, "result" => %{"task" => task}} = rpc(request("SendMessage", params))

    assert task == %{
             "id" => @task,
             "contextId" => @room,
             "status" => %{"state" => "TASK_STATE_SUBMITTED"}
           }

    params = put_in(params["message"]["contextId"], @room)
    assert %{"result" => %{"task" => ^task}} = rpc(request("SendMessage", params))

    Mimic.expect(Jidoka, :get_chat_turn, fn @principal, @room, @agent, @turn ->
      {:ok, %{id: @turn, status: :completed, reply: %{id: "saved-reply", text: "Saved text"}}}
    end)

    assert %{
             "result" => %{
               "id" => @task,
               "status" => %{"state" => "TASK_STATE_COMPLETED"},
               "artifacts" => [
                 %{"artifactId" => "saved-reply", "parts" => [%{"text" => "Saved text"}]}
               ]
             }
           } = rpc(request("GetTask", %{"id" => @task}))
  end

  test "maps saved failures, cancellation, and Link errors to A2A results" do
    task_query = request("GetTask", %{"id" => @task})
    cancel = request("CancelTask", %{"id" => @task})

    Mimic.expect(Jidoka, :get_chat_turn, fn @principal, @room, @agent, @turn ->
      {:ok, %{id: @turn, status: :failed, error: :private_backend_error}}
    end)

    assert %{"result" => task} = rpc(task_query)

    assert task == %{
             "id" => @task,
             "contextId" => @room,
             "status" => %{"state" => "TASK_STATE_FAILED"}
           }

    Mimic.expect(Jidoka, :cancel_chat_turn, fn @principal, @room, @agent, @turn ->
      {:ok, %{id: @turn, status: :cancelled}}
    end)

    assert %{"result" => %{"id" => @task, "status" => %{"state" => "TASK_STATE_CANCELED"}}} =
             rpc(cancel)

    for {reason, code} <- [
          {:turn_not_cancelable, -32_002},
          {:turn_not_found, -32_001},
          {:message_conflict, -32_602},
          {:backend_unavailable, -32_603}
        ] do
      Mimic.expect(Jidoka, :cancel_chat_turn, fn @principal, @room, @agent, @turn ->
        {:error, reason}
      end)

      assert %{"id" => 12, "error" => %{"code" => ^code}} = rpc(cancel)
    end
  end

  test "a blocking send subscribes before reading the saved outcome and then unsubscribes" do
    Mimic.set_mimic_global()

    Mimic.expect(Jidoka, :start_chat_conversation, fn @principal, @agent, "message-a" ->
      {:ok, %{id: @room}}
    end)

    Mimic.expect(Jidoka, :prompt_chat, fn @principal,
                                          @room,
                                          @agent,
                                          "first\nsecond",
                                          "message-a" ->
      {:ok, @turn}
    end)

    observer = self()

    Mimic.expect(Jidoka, :subscribe_chat_turn, fn @principal, @room, @agent, @turn ->
      send(observer, :subscribed)
      :ok
    end)

    Mimic.expect(Jidoka, :get_chat_turn, fn @principal, @room, @agent, @turn ->
      {:ok, %{id: @turn, message_id: "user-message"}}
    end)

    Mimic.expect(Jidoka, :get_chat_turn, fn @principal, @room, @agent, @turn ->
      assert_received :subscribed
      {:ok, %{id: @turn, status: :cancelled}}
    end)

    Mimic.expect(Jidoka, :unsubscribe_chat_turn, fn @turn -> :ok end)

    assert %{
             "result" => %{
               "task" => %{"id" => @task, "status" => %{"state" => "TASK_STATE_CANCELED"}}
             }
           } = rpc(request("SendMessage", %{"message" => message()}))
  end

  test "does not return a task result when the managed credential has been revoked" do
    credential_id = "01234567-8901-2345-6789-012345678901"
    managed_token = "jlk_" <> credential_id <> "." <> String.duplicate("s", 43)

    Mimic.expect(Jidoka.Accounts, :authenticate_link_credential, fn ^managed_token, "a2a" ->
      {:ok,
       %{
         id: credential_id,
         owner_id: "owner",
         binding_id: nil,
         expires_at: DateTime.add(DateTime.utc_now(), 300),
         grants: %{"chat.turn" => [@agent]}
       }}
    end)

    Mimic.expect(Jidoka, :get_chat_turn, fn {:human, "owner"}, @room, @agent, @turn ->
      {:ok, %{id: @turn, status: :completed, reply: %{id: "saved-reply", text: "An owner reply"}}}
    end)

    Mimic.expect(Jidoka.Accounts, :link_credential_active?, fn ^credential_id -> false end)

    conn =
      :post
      |> conn("/" <> @agent)
      |> Map.put(:body_params, request("GetTask", %{"id" => @task}))
      |> authenticate(managed_token)
      |> A2A.call(A2A.init([]))

    assert conn.status == 401
    assert get_resp_header(conn, "www-authenticate") == ["Bearer"]
    assert conn.resp_body == ""
  end

  def url, do: "https://jidoka.example.test"

  defp client(token, operations) do
    %{
      "id" => elem(@principal, 1),
      "token" => token,
      "grants" => Map.new(operations, &{&1, [@agent]})
    }
  end

  defp request(method, params),
    do: %{"jsonrpc" => "2.0", "id" => 12, "method" => method, "params" => params}

  defp message do
    %{
      "messageId" => "message-a",
      "role" => "ROLE_USER",
      "parts" => [%{"text" => "first"}, %{"text" => "second"}]
    }
  end

  defp rpc(body, opts \\ []) do
    conn =
      :post
      |> conn("/" <> @agent)
      |> Map.put(:body_params, body)
      |> authenticate(Keyword.get(opts, :token, @token))
      |> put_req_header("a2a-version", Keyword.get(opts, :version, "1.0"))
      |> A2A.call([])

    assert conn.status == 200
    JSON.decode!(conn.resp_body)
  end

  defp authenticate(conn, token), do: put_req_header(conn, "authorization", "Bearer " <> token)
end
