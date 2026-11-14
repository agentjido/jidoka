defmodule Jidoka.ChatTestAgentClient do
  @moduledoc false

  defdelegate get(agent_id), to: Jidoka.Agents

  def call(_agent_id, "jido.ai.request", %{"input" => input}, opts) do
    session = opts[:context].jido_ai_session
    run_id = "run_#{Jido.Id.uuid7()}"
    request_id = "request_#{Jido.Id.uuid7()}"
    now = System.system_time(:millisecond)
    refs = %{request_id: request_id, run_id: run_id}

    user =
      Jido.Thread.Entry.new(
        id: "message_#{Jido.Id.uuid7()}",
        kind: :ai_message,
        payload: %{role: :user, content: input},
        refs: refs,
        at: now
      )

    assistant =
      Jido.Thread.Entry.new(
        id: "message_#{Jido.Id.uuid7()}",
        kind: :ai_message,
        payload: %{
          role: :assistant,
          content: [
            %{type: :thinking, text: "private reasoning"},
            %{type: :text, text: "Reply: #{input}"}
          ]
        },
        refs: refs,
        at: now + 1
      )

    outcome =
      Jido.Thread.Entry.new(
        id: "outcome_#{Jido.Id.uuid7()}",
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
        id: "message_#{Jido.Id.uuid7()}",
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

  test "trusted history cannot write to another room", context do
    checked_room = stored_room(context.owner, "Checked")
    target_room = stored_room(Ecto.UUID.generate(), "Target")

    checked_message = message("checked", checked_room.id, "Checked room")
    target_message = message("target", target_room.id, "Target room")

    assert {:error, :invalid_room_messages} =
             Chat.append_messages(context.owner, checked_room.id, [
               checked_message,
               target_message
             ])

    assert {:ok, []} = Chat.Storage.list_messages(Chat.Domain, checked_room.id)
    assert {:ok, []} = Chat.Storage.list_messages(Chat.Domain, target_room.id)
  end

  test "room creation keeps one exact binding set", context do
    create_agent!("agent-a")
    create_agent!("agent-b")
    room_id = unique_id("room_exact-bindings")

    assert {:ok, room} =
             Chat.create_room(context.owner, ["agent-a"], %{id: room_id, title: "Exact"},
               jido: context.jido
             )

    assert [%{agent_id: "agent-a"}] = room.agents

    assert {:ok, repeated} =
             Chat.create_room(context.owner, ["agent-a"], %{id: room_id, title: "Exact"},
               jido: context.jido
             )

    assert [%{agent_id: "agent-a"}] = repeated.agents

    assert {:error, :storage_conflict} =
             Chat.create_room(context.owner, ["agent-b"], %{id: room_id, title: "Exact"},
               jido: context.jido
             )

    assert {:ok, [%{agent_id: "agent-a"}]} = Chat.Store.list_bindings(room_id)

    assert {:ok, ["human", %Jido.Agent.Address{id: "agent-a"}]} =
             Chat.Storage.get_members(Chat.Domain, room_id)
  end

  test "room creation enforces the runtime member limit before persistence", context do
    agent_ids = Enum.map(1..50, &"member-limit-#{&1}")
    Enum.each(agent_ids, &create_agent!/1)

    accepted_id = unique_id("room_member-limit-accepted")

    assert {:ok, room} =
             Chat.create_room(context.owner, Enum.take(agent_ids, 49), %{id: accepted_id},
               jido: context.jido
             )

    assert length(room.agents) == 49

    rejected_id = unique_id("room_member-limit-rejected")

    assert {:error, :invalid_room_agents} =
             Chat.create_room(context.owner, agent_ids, %{id: rejected_id}, jido: context.jido)

    assert {:ok, nil} = Chat.Storage.get_room(Chat.Domain, rejected_id)
    assert {:ok, []} = Chat.Store.list_bindings(rejected_id)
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

  test "concurrent first messages share one durable Agent Session", context do
    create_agent!("agent-one")

    assert {:ok, room} =
             Chat.create_room(context.owner, ["agent-one"], %{title: "Concurrent"},
               jido: context.jido
             )

    parent = self()

    Mimic.expect(Chat.Store, :list_bindings, 2, fn room_id ->
      result = Mimic.call_original(Chat.Store, :list_bindings, [room_id])
      send(parent, {:chat_bindings_loaded, self()})

      receive do
        :continue_chat_post -> result
      after
        5_000 -> raise "timed out while synchronizing concurrent Chat posts"
      end
    end)

    tasks =
      Enum.map(["First", "Second"], fn input ->
        Task.async(fn ->
          Chat.post_message(context.owner, room.id, input, jido: context.jido)
        end)
      end)

    callers =
      Enum.map(1..2, fn _index ->
        assert_receive {:chat_bindings_loaded, caller}, 5_000
        caller
      end)

    Enum.each(callers, &send(&1, :continue_chat_post))

    assert Enum.all?(Task.await_many(tasks, 30_000), &match?({:ok, %{replies: [_]}}, &1))

    assert {:ok, [binding]} =
             Mimic.call_original(Chat.Store, :list_bindings, [room.id])

    session_id = binding.session_id
    assert is_binary(session_id)

    assert {:ok, [session]} = Jidoka.Sessions.list("agent-one")
    assert session.id == session_id
    assert Enum.map(session.messages, & &1.role) == [:user, :assistant, :user, :assistant]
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

    create_agent!(id, jido: jido)

    assert {:ok, %{status: :hibernated}} = Jidoka.enable_agent(id, jido: jido)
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

    assert {:ok, ref} = Jido.agent_address(jido, room_id)

    assert {:ok, server} =
             Jido.start_agent(jido, Jidoka.Chat.LocalRoom,
               id: ref.id,
               persistence: :inherit,
               persistence_mode: :create
             )

    assert :ok = Jido.AgentServer.await_ready(server)
    assert :ok = Jido.stop_agent(jido, server)

    assert {:ok, checkpoint, revision} =
             Jido.Persistence.load_agent_with_revision(jido, Jidoka.Chat.LocalRoom, room_id)

    assert {:ok, room} =
             Chat.create_room(context.owner, ["agent-one"], %{id: room_id}, jido: jido)

    assert room.id == room_id
    assert {:error, :not_found} = Jido.resolve_agent(jido, ref)
    assert {:ok, room_server} = Jido.resolve_agent(jido, chat_ref!(jido, room_id))
    assert :ok = Jido.AgentServer.await_ready(room_server)

    assert {:ok, ^checkpoint, ^revision} =
             Jido.Persistence.load_agent_with_revision(jido, Jidoka.Chat.LocalRoom, room_id)
  end

  defp unique_id(prefix), do: "#{prefix}_#{Jido.Id.uuid7()}"

  defp chat_ref!(jido, room_id) do
    {:ok, ref} = Jido.agent_address(jido, room_id, partition: "chat")
    ref
  end

  defp stored_room(owner, title) do
    room = %{
      id: unique_id("room"),
      owner_user_id: owner,
      title: title,
      status: :open,
      metadata: %{}
    }

    assert {:ok, ^room} = Chat.Storage.put_room(Chat.Domain, room)
    room
  end

  defp message(id, room_id, text) do
    Message.new(%{
      id: "message_#{id}_#{Jido.Id.uuid7()}",
      room_id: room_id,
      actor: Actor.new(%{id: "human", kind: :human}),
      content: [Content.text(text)]
    })
  end

  defp create_agent!(id, opts \\ []) do
    assert {:ok, document} =
             Jidoka.Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: id,
               name: id
             })

    assert {:ok, _agent} = Jidoka.create_agent(document, opts)
  end

  defp restore_env(key, nil), do: Application.delete_env(:jidoka, key)
  defp restore_env(key, value), do: Application.put_env(:jidoka, key, value)
end
