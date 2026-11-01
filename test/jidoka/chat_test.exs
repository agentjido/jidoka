defmodule Jidoka.ChatTestAgentClient do
  @moduledoc false

  defdelegate get(agent_id), to: Jidoka.Agents

  def call(_agent_id, "jido.ai.request", %{"input" => input}, opts) do
    session = opts[:context].jido_ai_session
    run_id = "run_#{Jido.generate_id()}"
    request_id = "request_#{Jido.generate_id()}"
    now = System.system_time(:millisecond)
    refs = %{request_id: request_id, run_id: run_id}

    user =
      Jido.Thread.Entry.new(
        id: "message_#{Jido.generate_id()}",
        kind: :ai_message,
        payload: %{role: :user, content: input},
        refs: refs,
        at: now
      )

    assistant =
      Jido.Thread.Entry.new(
        id: "message_#{Jido.generate_id()}",
        kind: :ai_message,
        payload: %{role: :assistant, content: "Reply: #{input}"},
        refs: refs,
        at: now + 1
      )

    outcome =
      Jido.Thread.Entry.new(
        id: "outcome_#{Jido.generate_id()}",
        kind: :ai_request_outcome,
        payload: %{status: :completed},
        refs: refs,
        at: now + 2
      )

    entries = if input == "No assistant", do: [user, outcome], else: [user, assistant, outcome]

    {:ok,
     %{
       "session_id" => session.id,
       "session_entries" => Enum.map(entries, &Jido.Thread.Entry.encode/1)
     }}
  end
end

defmodule Jidoka.ChatTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Chat.{Actor, Content, Message}
  alias Jidoka.Chat
  alias Jidoka.Runtime

  setup do
    previous_session_client = Application.get_env(:jidoka, :sessions_agent_client)

    Application.put_env(:jidoka, :sessions_agent_client, Jidoka.ChatTestAgentClient)

    jido = __MODULE__.Jido
    start_supervised!({Jido, name: jido, namespace: "jidoka-chat-test"})

    on_exit(fn ->
      restore_env(:sessions_agent_client, previous_session_client)
    end)

    %{jido: jido, owner: Ecto.UUID.generate()}
  end

  test "the Ash adapter implements Jido Chat room and history storage", context do
    room = %{
      id: unique_id("room"),
      owner_user_id: context.owner,
      title: "Storage",
      status: :open,
      metadata: %{"kind" => "test"}
    }

    assert {:ok, ^room} = Chat.Storage.put_room(Chat.Domain, room)
    assert {:ok, ^room} = Chat.Storage.get_room(Chat.Domain, room.id)
    assert {:ok, ["human"]} = Chat.Storage.put_members(Chat.Domain, room.id, ["human"])
    assert {:ok, ["human"]} = Chat.Storage.get_members(Chat.Domain, room.id)

    assert {:ok, before_repeat} =
             Ash.get(Jidoka.Chat.Room, room.id,
               domain: Jidoka.Chat.Domain,
               authorize?: false
             )

    assert {:ok, ["human"]} = Chat.Storage.put_members(Chat.Domain, room.id, ["human"])

    assert {:ok, after_repeat} =
             Ash.get(Jidoka.Chat.Room, room.id,
               domain: Jidoka.Chat.Domain,
               authorize?: false
             )

    assert after_repeat.updated_at == before_repeat.updated_at

    message =
      Message.new(%{
        id: "message_#{Jido.generate_id()}",
        room_id: room.id,
        actor: Actor.new(%{id: "human", kind: :human}),
        content: [Content.text("Hello")]
      })

    assert {:ok, ^message} = Chat.Storage.append_message(Chat.Domain, message)
    assert {:ok, ^message} = Chat.Storage.append_message(Chat.Domain, message)
    assert {:ok, [^message]} = Chat.Storage.list_messages(Chat.Domain, room.id)

    conflict = Message.new(%{message | content: [Content.text("Changed")]})
    assert {:error, :message_conflict} = Chat.Storage.append_message(Chat.Domain, conflict)

    committed_room = %{
      id: unique_id("room"),
      owner_user_id: context.owner,
      title: "Committed",
      status: :open,
      metadata: %{}
    }

    assert {:error, :invalid_storage_command} =
             Chat.Storage.commit(Chat.Domain, [
               {:put_room, committed_room},
               {:unsupported, :command}
             ])

    assert {:ok, nil} = Chat.Storage.get_room(Chat.Domain, committed_room.id)

    assert {:ok, [^committed_room, ["human"]]} =
             Chat.Storage.commit(Chat.Domain, [
               {:put_room, committed_room},
               {:put_members, committed_room.id, ["human"]}
             ])
  end

  test "a direct room keeps shared history and one private Agent Session", context do
    create_agent!("agent-one")

    assert {:ok, room} =
             Chat.create_room(context.owner, ["agent-one"], %{title: "Direct"},
               jido: context.jido
             )

    assert [%{agent_id: "agent-one", response_policy: :always, session_id: nil}] = room.agents

    assert {:ok, %{message: human, replies: [reply]}} =
             Chat.post_message(context.owner, room.id, "Hello", jido: context.jido)

    assert Message.fallback_text(human) == "Hello"
    assert human.actor.kind == :human
    assert human.actor.id == context.owner
    assert Message.fallback_text(reply) == "Reply: Hello"
    assert reply.actor.kind == :agent
    assert reply.actor.display_name == "agent-one"
    assert reply.role == :assistant

    assert {:ok, [^human, ^reply]} = Chat.list_messages(context.owner, room.id)
    assert {:ok, updated} = Chat.get_room(context.owner, room.id)
    assert [%{agent_id: "agent-one", session_id: session_id}] = updated.agents
    assert is_binary(session_id)

    assert {:ok, session} = Jidoka.Sessions.get(session_id)
    assert Enum.map(session.messages, & &1.role) == [:user, :assistant]

    assert {:error, {:agent_reply_failed, "agent-one", :assistant_message_not_found}} =
             Chat.post_message(context.owner, room.id, "No assistant", jido: context.jido)

    assert {:ok, messages} = Chat.list_messages(context.owner, room.id)

    assert Enum.map(messages, &Message.fallback_text/1) == [
             "Hello",
             "Reply: Hello",
             "No assistant"
           ]
  end

  test "a group room runs only mentioned Agents", context do
    create_agent!("agent-a")
    create_agent!("agent-b")

    assert {:ok, room} =
             Chat.create_room(context.owner, ["agent-a", "agent-b"], %{title: "Group"},
               jido: context.jido
             )

    assert Enum.all?(room.agents, &(&1.response_policy == :mentioned))

    assert {:ok, %{replies: []}} =
             Chat.post_message(context.owner, room.id, "Anyone?", jido: context.jido)

    assert {:ok, %{replies: [reply]}} =
             Chat.post_message(context.owner, room.id, "Agent B?",
               jido: context.jido,
               mentions: ["agent-b"]
             )

    assert reply.actor.id == "agent-b"

    assert {:ok, messages} = Chat.list_messages(context.owner, room.id)

    assert Enum.map(messages, &Message.fallback_text/1) == [
             "Anyone?",
             "Agent B?",
             "Reply: Agent B?"
           ]
  end

  test "a room partition survives durable reconciliation with the same ID", context do
    id = unique_id("room_shared")
    jido = Module.concat(__MODULE__, "Partition#{System.unique_integer([:positive])}")

    start_supervised!(
      {Jido,
       name: jido,
       namespace: "jidoka-chat-partition-#{System.unique_integer([:positive])}",
       persistence: Jidoka.Storage.checkpoint_adapter(),
       agent_server: [persistence: :inherit, idle_policy: :hibernate]},
      id: jido
    )

    create_agent!(id)

    assert {:ok, %{status: :dormant}} = Jidoka.enable_agent(id, jido: jido)
    assert {:ok, _agent} = Jidoka.thaw_agent(id, jido: jido)
    assert [{^id, durable_pid}] = Jido.list_agents(jido)

    assert {:ok, room} =
             Chat.create_room(context.owner, [id], %{id: id, title: "Partitioned"}, jido: jido)

    assert [{^id, ^durable_pid}] = Jido.list_agents(jido)
    assert [{^id, room_pid}] = Jido.list_agents(jido, partition: "chat")
    assert is_pid(room_pid)
    refute room_pid == durable_pid

    assert %{"agents" => 1, "running_agents" => 1} =
             Runtime.status(jido: jido)

    assert :ok = Jidoka.Agents.reconcile(jido: jido)
    assert [{^id, ^durable_pid}] = Jido.list_agents(jido)
    assert {:ok, ^room_pid} = Jido.resolve_agent(jido, chat_ref!(jido, id))

    assert {:ok, %{message: message, replies: [_reply]}} =
             Chat.post_message(context.owner, room.id, "Still running", jido: jido)

    assert Message.fallback_text(message) == "Still running"
  end

  test "a local room ignores a stale Jido checkpoint", context do
    create_agent!("agent-one")
    room_id = unique_id("room_stale-checkpoint")
    jido = Module.concat(__MODULE__, "Persistent#{System.unique_integer([:positive])}")

    start_supervised!(
      {Jido,
       name: jido,
       namespace: "jidoka-chat-persistent-#{System.unique_integer([:positive])}",
       persistence: Jidoka.Storage.checkpoint_adapter(),
       agent_server: [persistence: :inherit, idle_policy: :hibernate]},
      id: jido
    )

    assert {:ok, ref} = Jido.agent_ref(jido, room_id)

    assert {:ok, server} =
             Jido.start_agent_ref(jido, ref, Jidoka.Chat.LocalRoom,
               persistence: :inherit,
               persistence_mode: :create
             )

    assert :ok = Jido.AgentServer.await_ready(server)
    assert :ok = Jido.stop_agent_ref(jido, ref)
    assert {:ok, [_checkpoint]} = Jidoka.Storage.checkpoint_records()

    assert {:ok, room} =
             Chat.create_room(context.owner, ["agent-one"], %{id: room_id}, jido: jido)

    assert room.id == room_id
    assert {:error, :not_found} = Jido.resolve_agent(jido, ref)
    assert {:ok, room_server} = Jido.resolve_agent(jido, chat_ref!(jido, room_id))
    assert :ok = Jido.AgentServer.await_ready(room_server)
    assert {:ok, [_checkpoint]} = Jidoka.Storage.checkpoint_records()
  end

  defp unique_id(prefix), do: "#{prefix}_#{Jido.generate_id()}"

  defp chat_ref!(jido, room_id) do
    {:ok, ref} = Jido.agent_ref(jido, room_id, partition: "chat")
    ref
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
