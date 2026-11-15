defmodule Jidoka.SessionsRecoveryTestClient do
  @moduledoc false

  alias Jido.Signal
  alias Jidoka.Agents.Operation

  def get(agent_id) do
    {:ok,
     %{
       id: agent_id,
       name: agent_id,
       stored: %{stream_version: 3, definition_version: 1},
       derived: %{operations: [%{"signal_type" => "jido.ai.request"}]}
     }}
  end

  def find_operation(agent_id, idempotency_key) do
    state = Agent.get(pid(), & &1)

    case Map.get(state.by_key, {agent_id, idempotency_key}) do
      nil -> {:error, :agent_operation_not_found}
      operation_id -> {:ok, Map.fetch!(state.by_id, operation_id)}
    end
  end

  def submit_operation(agent_id, %Signal{} = signal, idempotency_key, opts) do
    Agent.get_and_update(pid(), fn state ->
      case Map.get(state.by_key, {agent_id, idempotency_key}) do
        nil -> create_operation(state, agent_id, signal, idempotency_key, opts)
        operation_id -> {{:ok, Map.fetch!(state.by_id, operation_id)}, state}
      end
    end)
  end

  def get_operation(operation_id, _opts) do
    Agent.get(pid(), fn state ->
      case Map.get(state.by_id, operation_id) do
        nil -> {:error, :agent_operation_not_found}
        operation -> {:ok, operation}
      end
    end)
  end

  def acknowledge_operation(operation_id, _opts) do
    Agent.get_and_update(pid(), fn state ->
      case Map.get(state.by_id, operation_id) do
        nil ->
          {{:error, :agent_operation_not_found}, state}

        operation ->
          acknowledged = %{operation | state: :acknowledged, acknowledged_at: DateTime.utc_now()}
          state = put_in(state.by_id[operation_id], acknowledged)
          {{:ok, acknowledged}, state}
      end
    end)
  end

  def submissions, do: Agent.get(pid(), & &1.submissions)

  defp create_operation(state, agent_id, signal, idempotency_key, opts) do
    selected = opts[:context].jido_ai_session
    input = Map.get(signal.data, :input, Map.get(signal.data, "input"))
    response = response(selected.id, input)
    operation_id = Ecto.UUID.generate()
    now = DateTime.utc_now()

    reply = Signal.new!("jido.ai.response", response, source: "/tests/sessions-recovery")

    result = %{
      "turn_id" => operation_id,
      "status" => "committed",
      "durability" => "durable",
      "agent_revision" => 1,
      "persistence_revision" => 1,
      "completed_at_ms" => System.system_time(:millisecond),
      "reply" => Signal.Codec.to_map(reply),
      "error" => nil,
      "effects" => "none"
    }

    operation = %Operation{
      id: operation_id,
      agent_id: agent_id,
      idempotency_key: idempotency_key,
      signal: Signal.Codec.to_map(signal),
      state: :terminal,
      result_status: :committed,
      result: result,
      completed_at_ms: result["completed_at_ms"],
      acknowledged_at: nil,
      inserted_at: now,
      updated_at: now
    }

    state = %{
      state
      | by_key: Map.put(state.by_key, {agent_id, idempotency_key}, operation_id),
        by_id: Map.put(state.by_id, operation_id, operation),
        submissions: state.submissions + 1
    }

    {{:ok, operation}, state}
  end

  defp response(session_id, input) do
    request_id = "request-#{Ecto.UUID.generate()}"
    run_id = "run-#{Ecto.UUID.generate()}"
    refs = %{request_id: request_id, run_id: run_id}
    now = System.system_time(:millisecond)

    entries = response_entries(input, refs, now, run_id)

    %{
      "session_id" => session_id,
      "session_entries" => Enum.map(entries, &Jido.Thread.Entry.encode/1),
      "request_id" => request_id,
      "run_id" => run_id
    }
  end

  defp response_entries("No assistant", refs, now, run_id) do
    [
      entry(:user, "No assistant", refs, now),
      outcome_entry(refs, now + 1, run_id)
    ]
  end

  defp response_entries(input, refs, now, run_id) do
    [
      entry(:user, input, refs, now),
      entry(:assistant, "Reply: #{input}", refs, now + 1),
      outcome_entry(refs, now + 2, run_id)
    ]
  end

  defp outcome_entry(refs, at, run_id) do
    Jido.Thread.Entry.new(
      id: "outcome-#{run_id}",
      kind: :ai_request_outcome,
      payload: %{status: :completed},
      refs: refs,
      at: at
    )
  end

  defp entry(role, content, refs, at) do
    Jido.Thread.Entry.new(
      id: "message-#{Ecto.UUID.generate()}",
      kind: :ai_message,
      payload: %{role: role, content: content},
      refs: refs,
      at: at
    )
  end

  defp pid, do: Application.fetch_env!(:jidoka, :sessions_recovery_test_client)
end

defmodule Jidoka.Sessions.RecoveryTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Sessions
  alias Jidoka.Sessions.{AgentBoundary, RecoveryCoordinator, Store}
  alias Jidoka.Chat.RecoveryCoordinator, as: ChatRecoveryCoordinator
  alias Jidoka.SessionsRecoveryTestClient, as: Client

  setup do
    previous_client = Application.get_env(:jidoka, :sessions_agent_client)
    previous_pid = Application.get_env(:jidoka, :sessions_recovery_test_client)

    client =
      start_supervised!({Agent, fn -> %{by_key: %{}, by_id: %{}, submissions: 0} end})

    Application.put_env(:jidoka, :sessions_agent_client, Client)
    Application.put_env(:jidoka, :sessions_recovery_test_client, client)

    on_exit(fn ->
      restore_env(:sessions_agent_client, previous_client)
      restore_env(:sessions_recovery_test_client, previous_pid)
    end)

    :ok
  end

  test "saves input, publishes once, and returns one outcome for a repeated client key" do
    session = create_session!()

    assert {:ok, response} =
             Sessions.send_message(session.id, "Hello",
               idempotency_key: "client-request-1",
               context: %{tenant: "test"}
             )

    assert response["session_id"] == session.id
    assert Client.submissions() == 1

    assert {:ok, repeated} =
             Sessions.send_message(session.id, "Hello",
               idempotency_key: "client-request-1",
               context: %{"tenant" => "test"}
             )

    assert repeated == response
    assert Client.submissions() == 1

    assert {:ok, stored} = Store.get(session.id)
    assert Enum.map(stored.messages, & &1.role) == [:user, :assistant]

    assert {:error, {:session_request_idempotency_conflict, _request_id}} =
             Sessions.send_message(session.id, "Different",
               idempotency_key: "client-request-1",
               context: %{"tenant" => "test"}
             )
  end

  test "a recovery coordinator submits and publishes a request saved before submit" do
    session = create_session!()

    assert {:ok, request} =
             Store.put_request(session.id, "saved-before-submit", %{
               input: "Recover",
               stream: false,
               input_visibility: :visible,
               caller_context: %{}
             })

    coordinator = start_coordinator()

    assert {:ok, %{pending: 1, published: 1, failed: 0}} =
             RecoveryCoordinator.run_once(coordinator, timeout: 5_000)

    assert {:ok,
            %{state: :published, operation_id: operation_id, acknowledged_at: acknowledged_at}} =
             Store.get_request(request.id)

    assert is_binary(operation_id)
    assert %DateTime{} = acknowledged_at
    assert Client.submissions() == 1
    assert {:ok, %{messages: [_, _]}} = Store.get(session.id)
  end

  test "an enabled recovery coordinator polls after an empty batch" do
    session = create_session!()
    parent = self()
    reference = make_ref()
    handler_id = "sessions-recovery-poll-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler_id,
        [:jidoka, :sessions, :recovery],
        fn _event, _measurements, metadata, _config ->
          send(parent, {reference, metadata.result})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
    _coordinator = start_auto_coordinator()

    assert_receive {^reference, :completed}, 1_000

    assert {:ok, request} =
             Store.put_request(session.id, "poll-after-empty", %{
               input: "Poll",
               stream: false,
               input_visibility: :visible,
               caller_context: %{}
             })

    assert_receive {^reference, :completed}, 1_000

    assert {:ok, %{state: :published, acknowledged_at: %DateTime{}}} =
             Store.get_request(request.id)
  end

  test "recovery after transcript publication only acknowledges the exact operation" do
    session = create_session!()

    assert {:ok, request} =
             Store.put_request(session.id, "ack-gap", %{
               input: "Once",
               stream: false,
               input_visibility: :visible,
               caller_context: %{}
             })

    signal =
      Jido.Signal.new!(
        "jido.ai.request",
        %{"input" => "Once", "stream" => false},
        source: "/tests/sessions-recovery"
      )

    context = %{jido_ai_session: Jidoka.Sessions.ThreadCodec.to_session(session)}

    assert {:ok, operation} =
             Client.submit_operation(
               session.agent_id,
               signal,
               "session-request:#{request.id}",
               context: context
             )

    assert {:ok, _request} = Store.attach_operation(request.id, operation.id)
    assert {:ok, response, entries} = operation_response(operation)

    response =
      Map.put(
        response,
        "large_result",
        for index <- 1..250, into: %{} do
          {"entry_#{index}", %{"content" => String.duplicate("browser verification ", 20)}}
        end
      )

    assert {:ok, %{state: :published, acknowledged_at: nil}} =
             Store.publish_request(request.id, response, entries)

    assert {:ok, %{messages: [_, _]}} = Store.get(session.id)

    coordinator = start_coordinator()

    assert {:ok, %{pending: 1, published: 1, failed: 0}} =
             RecoveryCoordinator.run_once(coordinator, timeout: 5_000)

    assert {:ok, %{state: :published, acknowledged_at: acknowledged_at}} =
             Store.get_request(request.id)

    assert %DateTime{} = acknowledged_at
    assert {:ok, %{state: :acknowledged}} = Client.get_operation(operation.id, [])
    assert {:ok, %{messages: [_, _]}} = Store.get(session.id)
    assert Client.submissions() == 1

    assert {:ok, response} =
             Sessions.send_message(session.id, "Once", idempotency_key: "ack-gap")

    assert response["session_id"] == session.id
    assert Client.submissions() == 1
    assert {:ok, %{messages: [_, _]}} = Store.get(session.id)
  end

  test "the Chat coordinator publishes a saved Session result once after restart" do
    owner = Ecto.UUID.generate()
    agent_id = "chat-recovery-#{System.unique_integer([:positive])}"
    create_agent!(agent_id)

    assert {:ok, room} =
             Jidoka.Chat.create_room(owner, [agent_id], %{title: "Recovery"})

    assert {:ok, [binding]} = Jidoka.Chat.Store.list_bindings(room.id)
    assert {:ok, session} = Jidoka.Sessions.create(agent_id, title: room.title)
    assert {:ok, binding} = Jidoka.Chat.Store.put_session(binding, session.id)

    assert {:ok, request} =
             Store.put_request(session.id, "chat-recovery-request", %{
               input: "Recover room reply",
               stream: false,
               input_visibility: :internal,
               handoff: :chat,
               caller_context: %{
                 "jidoka_chat_binding_id" => binding.id,
                 "jidoka_chat_room_id" => room.id,
                 "jidoka_chat_room_message_id" => nil,
                 "jidoka_chat_reply_metadata" => %{"source" => "recovery-test"}
               }
             })

    assert {:ok, response} = Sessions.recover_request(request.id)
    assert response["session_id"] == session.id

    assert {:ok, %{state: :published, acknowledged_at: nil}} =
             Store.get_request(request.id)

    assert {:ok, []} = Jidoka.Chat.list_messages(owner, room.id)

    coordinator = start_chat_coordinator()

    assert {:ok, %{pending: 1, published: 1, failed: 0}} =
             ChatRecoveryCoordinator.run_once(coordinator, timeout: 5_000)

    assert {:ok, [reply]} = Jidoka.Chat.list_messages(owner, room.id)
    assert Jido.Chat.Message.fallback_text(reply) == "Reply: Recover room reply"
    assert reply.metadata["source"] == "recovery-test"

    assert {:ok, %{state: :published, acknowledged_at: acknowledged_at}} =
             Store.get_request(request.id)

    assert %DateTime{} = acknowledged_at

    assert {:ok, %{pending: 0, published: 0, failed: 0}} =
             ChatRecoveryCoordinator.run_once(coordinator, timeout: 5_000)

    assert {:ok, [^reply]} = Jidoka.Chat.list_messages(owner, room.id)
    assert Client.submissions() == 1
  end

  test "a repeated Chat client key returns one human message and one Agent reply" do
    owner = Ecto.UUID.generate()
    agent_id = "chat-idempotency-#{System.unique_integer([:positive])}"
    create_agent!(agent_id)

    assert {:ok, room} =
             Jidoka.Chat.create_room(owner, [agent_id], %{title: "Idempotency"})

    assert {:ok, first} =
             Jidoka.Chat.post_message(owner, room.id, "Hello",
               idempotency_key: "client-chat-request"
             )

    assert {:ok, repeated} =
             Jidoka.Chat.post_message(owner, room.id, "Hello",
               idempotency_key: "client-chat-request"
             )

    assert repeated == first
    assert Client.submissions() == 1

    assert {:ok, [human, reply]} = Jidoka.Chat.list_messages(owner, room.id)
    assert Jido.Chat.Message.fallback_text(human) == "Hello"
    assert Jido.Chat.Message.fallback_text(reply) == "Reply: Hello"

    assert {:ok, %{agents: [%{session_id: session_id}]}} =
             Jidoka.Chat.get_room(owner, room.id)

    assert {:ok, %{messages: [_, _]}} = Sessions.get(session_id)

    assert {:error, :room_message_conflict} =
             Jidoka.Chat.post_message(owner, room.id, "Changed",
               idempotency_key: "client-chat-request"
             )

    assert {:ok, [^human, ^reply]} = Jidoka.Chat.list_messages(owner, room.id)
    assert Client.submissions() == 1
  end

  test "Chat acknowledges a terminal response without an assistant message" do
    owner = Ecto.UUID.generate()
    agent_id = "chat-no-assistant-#{System.unique_integer([:positive])}"
    create_agent!(agent_id)

    assert {:ok, room} =
             Jidoka.Chat.create_room(owner, [agent_id], %{title: "No assistant"})

    assert {:error, {:agent_reply_failed, ^agent_id, :assistant_message_not_found}} =
             Jidoka.Chat.post_message(owner, room.id, "No assistant",
               idempotency_key: "client-no-assistant"
             )

    assert {:ok, %{agents: [%{session_id: session_id}]}} =
             Jidoka.Chat.get_room(owner, room.id)

    assert {:ok, [binding]} = Jidoka.Chat.Store.list_bindings(room.id)
    assert {:ok, [human]} = Jidoka.Chat.list_messages(owner, room.id)
    request_key = "chat-message:#{human.id}:#{binding.id}"

    assert {:ok, %{state: :published, acknowledged_at: %DateTime{}}} =
             Store.get_request(session_id, request_key)

    assert {:ok, []} = Store.incomplete_requests(:chat, 10)
    assert Jido.Chat.Message.fallback_text(human) == "No assistant"
    assert Client.submissions() == 1
  end

  defp start_coordinator do
    id = {:session_recovery_coordinator, make_ref()}
    name = {:global, id}

    start_supervised!(
      Supervisor.child_spec(
        {RecoveryCoordinator,
         name: name, enabled: false, poll_interval: 10, batch_size: 10, timeout: 5_000},
        id: id,
        restart: :temporary
      )
    )

    name
  end

  defp start_chat_coordinator do
    id = {:chat_recovery_coordinator, make_ref()}
    name = {:global, id}

    start_supervised!(
      Supervisor.child_spec(
        {ChatRecoveryCoordinator,
         name: name, enabled: false, poll_interval: 10, batch_size: 10, timeout: 5_000},
        id: id,
        restart: :temporary
      )
    )

    name
  end

  defp start_auto_coordinator do
    id = {:automatic_session_recovery_coordinator, make_ref()}
    name = {:global, id}

    start_supervised!(
      Supervisor.child_spec(
        {RecoveryCoordinator,
         name: name, enabled: true, poll_interval: 25, batch_size: 10, timeout: 5_000},
        id: id,
        restart: :temporary
      )
    )

    name
  end

  defp create_session! do
    id = "session_#{System.unique_integer([:positive])}"

    assert {:ok, session} =
             Store.create(
               %AgentBoundary{
                 agent_id: "agent-session-recovery",
                 stream_version: 3,
                 definition_version: 1
               },
               %{id: id}
             )

    session
  end

  defp operation_response(operation) do
    response = get_in(operation.result, ["reply", "data"])
    {:ok, response, response["session_entries"]}
  end

  defp create_agent!(id) do
    assert {:ok, document} =
             Jidoka.Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: id,
               name: id
             })

    assert {:ok, _agent} = Jidoka.create_agent(document)
  end

  defp restore_env(key, nil), do: Application.delete_env(:jidoka, key)
  defp restore_env(key, value), do: Application.put_env(:jidoka, key, value)
end
