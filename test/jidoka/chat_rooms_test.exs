defmodule Jidoka.ChatRoomsTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Chat.Message
  alias Jidoka.Chat.{NativeRoom, NativeRuntime, NativeStorage}
  alias JidokaTest.Agents.ActionSessionAgent

  @owner {:human, "owner"}
  @helper {:agent, "helper"}
  @other {:human, "other"}

  test "opens one main Agent Chat and lists only the owner's Chats with that Agent" do
    assert {:error, :agent_not_found} = Jidoka.open_agent_chat(@owner, "absent")

    assert {:ok, _} =
             Jidoka.create_agent(JidokaTest.DefinitionFixtures.document("helper", "Helper"))

    assert [{:ok, main}, {:ok, duplicate}] =
             1..2
             |> Enum.map(fn _ ->
               Task.async(fn -> Jidoka.open_agent_chat(@owner, "helper") end)
             end)
             |> Task.await_many()

    assert main.id == duplicate.id
    assert main.private_chat == %{agent_id: "helper", kind: :main}
    assert {:ok, _} = Jidoka.open_agent_chat(@other, "helper")
    assert {:ok, _} = Jidoka.create_chat_group(@owner, [@helper])
    assert {:ok, _} = Jidoka.open_chat_dm(@owner, [@owner, @helper, @other])
    assert {:ok, separate} = Jidoka.start_chat_conversation(@owner, "helper", "first")
    assert {:ok, %{id: id}} = Jidoka.start_chat_conversation(@owner, "helper", "first")
    assert id == separate.id
    assert {:ok, next} = Jidoka.start_chat_conversation(@owner, "helper", "second")
    assert next.id != separate.id

    assert {:ok, %{rooms: [first], next: cursor}} =
             Jidoka.list_chat_rooms(@owner, agent_id: "helper", limit: 1)

    assert {:ok, %{rooms: remaining, next: nil}} =
             Jidoka.list_chat_rooms(@owner, agent_id: "helper", after: cursor)

    assert Enum.sort(Enum.map([first | remaining], & &1.id)) ==
             Enum.sort([main.id, separate.id, next.id])

    assert separate.private_chat == %{agent_id: "helper", kind: :separate}
    assert {:error, :room_not_found} = Jidoka.get_chat_room(@other, separate.id)
  end

  test "restores Rooms from Ash in the shared Jido instance without checkpoints" do
    start_supervised!(Jidoka.Jido)
    {runtime, _opts} = child = Jidoka.Chat.runtime_child()
    start_supervised!(child)
    assert {:ok, first} = Jidoka.create_chat_group(@owner, [@helper], %{title: "First"})
    assert {:ok, second} = Jidoka.create_chat_group(@owner, [@helper], %{title: "Second"})
    assert {:ok, message} = Jidoka.post_chat_message(@owner, first.id, "One")
    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, first.id, partition: "chat")
    assert {:ok, [%{signal: signal}]} = NativeStorage.list_history(nil, first.id, [])
    assert signal.data["room"] == address

    assert {:ok, %{state: :running, pid: room_pid, ref: ^address}} =
             NativeRuntime.room_runtime_status(first.id)

    assert {:ok, ^room_pid} = Jido.resolve_agent(Jidoka.Jido, address)
    assert %{persistence_revision: nil} = Jido.AgentServer.snapshot(room_pid)
    assert {:ok, %{state: :running}} = NativeRuntime.room_runtime_status(second.id)
    assert {:ok, [_first, _second]} = NativeRuntime.list_rooms()

    assert {:ok, agent_address} = Jido.agent_address(Jidoka.Jido, first.id)

    assert {:ok, ^agent_address} =
             Jido.create_agent(Jidoka.Jido, agent_address, ActionSessionAgent)

    assert {:ok, agent_pid} = Jido.activate_agent(Jidoka.Jido, agent_address)
    assert agent_pid != room_pid
    assert %{persistence_revision: 0} = Jido.AgentServer.snapshot(agent_pid)

    assert :ok = stop_supervised(runtime)
    assert :ok = stop_supervised(Jidoka.Jido)
    start_supervised!(Jidoka.Jido)
    start_supervised!(child)

    assert {:ok, %{state: :running, pid: restored_room, ref: ^address}} =
             NativeRuntime.room_runtime_status(first.id)

    assert restored_room != room_pid

    assert %{persistence_revision: nil, agent: %{state: %{room: %{messages: [restored]}}}} =
             Jido.AgentServer.snapshot(restored_room)

    assert restored.id == message.id

    assert {:error, :not_found} =
             Jido.Persistence.load_agent(Jidoka.Jido, NativeRoom, first.id, partition: "chat")

    assert {:ok, restored_agent} = Jido.activate_agent(Jidoka.Jido, agent_address)
    assert %{persistence_revision: 0} = Jido.AgentServer.snapshot(restored_agent)

    assert {:ok, %{state: :running}} = NativeRuntime.room_runtime_status(second.id)
    assert {:ok, [%{message_id: id, sequence: 1}]} = NativeRuntime.list_room_history(first.id)
    assert id == message.id
    assert {:ok, []} = NativeRuntime.list_room_history(second.id)
  end

  test "searches authorized text and includes a versioned summary in context" do
    assert {:ok, room} = Jidoka.create_chat_group(@owner, [@helper])
    assert {:ok, root} = Jidoka.post_chat_message(@owner, room.id, "The deployment decision")

    assert {:ok, _reply} =
             Jidoka.post_chat_message(@helper, room.id, %{
               text: "Deployment approved",
               reply_to_id: root.id
             })

    assert {:ok, %{messages: [%{text: "Deployment approved"}]}} =
             Jidoka.read_chat_history(
               @helper,
               room.id,
               {:search, "deployment",
                [
                  thread_id: root.id,
                  author: @helper
                ]}
             )

    assert {:error, :room_not_found} =
             Jidoka.read_chat_history(@other, room.id, {:search, "deployment", []})

    assert {:ok, %{revision: 0, messages: [source]}} =
             Jidoka.chat_summary_batch(@owner, room.id, root.id)

    assert {:ok, %{revision: 1}} =
             Jidoka.save_chat_summary(
               @owner,
               room.id,
               root.id,
               0,
               [source.id],
               "Deployment approved."
             )

    assert {:error, :summary_conflict} =
             Jidoka.save_chat_summary(@owner, room.id, root.id, 0, [source.id], "Stale summary.")

    assert {:ok, trigger} =
             Jidoka.post_chat_message(@owner, room.id, %{text: "When?", reply_to_id: root.id})

    assert {:ok, %{summary: %{revision: 1, sources: %{"message_ids" => [id]}}}} =
             Jidoka.read_chat_history(@helper, room.id, {:context, trigger.id})

    assert id == source.id
  end

  test "native room storage uses room-scoped cursors for history and membership" do
    start_supervised!(Jidoka.Jido)

    assert {:ok, first} = Jidoka.create_chat_group(@owner, [@helper, @other])
    assert {:ok, second} = Jidoka.create_chat_group(@owner, [@other])
    assert {:ok, root} = Jidoka.post_chat_message(@owner, first.id, "Question")

    assert {:ok, reply} =
             Jidoka.post_chat_message(@helper, first.id, %{
               text: "Answer",
               reply_to_id: root.id,
               mentions: [@other]
             })

    assert {:ok, outside} = Jidoka.post_chat_message(@owner, second.id, "Other room")

    assert {:ok, [%{message_id: id}]} =
             NativeStorage.list_history(nil, first.id, before: reply.id)

    assert id == root.id

    assert {:ok, [%{message_id: id, signal: signal}]} =
             NativeStorage.list_history(nil, first.id, after: root.id, thread_id: root.id)

    assert id == reply.id
    assert signal.data["mentions"] == ["human:other"]

    assert {:error, :invalid_history_cursor} =
             NativeStorage.list_history(nil, first.id, after: outside.id)

    assert {:ok, _room} = Jidoka.remove_chat_member(@owner, first.id, @other)

    assert {:ok, [%{member: "human:other", status: :revoked}]} =
             NativeStorage.list_memberships(nil, first.id, status: :revoked)

    assert {:ok, [%{member: "human:owner", status: :active}]} =
             NativeStorage.list_memberships(nil, first.id, status: :active, after: "human:other")

    assert {:ok, [%{id: cursor}]} = NativeStorage.list_rooms(nil, kind: :group, limit: 1)
    assert {:ok, [%{id: next}]} = NativeStorage.list_rooms(nil, kind: :group, after: cursor)
    assert Enum.sort([cursor, next]) == Enum.sort([first.id, second.id])

    assert {:error, :invalid_room_cursor} =
             NativeStorage.list_rooms(nil, after: "missing-room")
  end

  test "groups share Agents while keeping membership, posts, and settings independent" do
    assert {:ok, first} = Jidoka.create_chat_group(@owner, [@helper], %{title: "First"})
    assert {:ok, second} = Jidoka.create_chat_group(@owner, [@helper], %{title: "Second"})
    assert first.id != second.id
    assert {:ok, %{rooms: rooms}} = Jidoka.list_chat_rooms(@helper)
    assert Enum.map(rooms, & &1.id) == Enum.sort([first.id, second.id])

    assert :ok = Jidoka.subscribe_chat(@helper, first.id)
    assert {:error, :room_not_found} = Jidoka.subscribe_chat(@other, first.id)

    assert {:ok, %Message{} = parent} =
             Jidoka.post_chat_message(@owner, first.id, "Question", idempotency_key: "one")

    assert_receive {:chat_changed, room_id}
    assert room_id == first.id

    assert {:ok, ^parent} =
             Jidoka.post_chat_message(@owner, first.id, "Question", idempotency_key: "one")

    assert {:error, :message_conflict} =
             Jidoka.post_chat_message(@owner, first.id, "Changed", idempotency_key: "one")

    assert {:ok, %Message{actor: %{kind: :agent, id: "helper"}}} =
             Jidoka.post_chat_message(@helper, first.id, %{text: "Answer", reply_to_id: parent.id})

    assert {:ok, []} = Jidoka.list_chat_messages(@helper, second.id)
    assert {:error, :room_not_found} = Jidoka.get_chat_room(@other, first.id)

    assert {:ok, %{revision: 2, access: :open}} =
             Jidoka.update_chat_room(@owner, first.id, 1, %{access: :open})

    assert {:error, :revision_conflict} =
             Jidoka.update_chat_room(@owner, first.id, 1, %{title: "Stale"})

    assert {:ok, _room} = Jidoka.join_chat_room(@other, first.id)
    assert {:ok, [_first, _second]} = Jidoka.list_chat_messages(@other, first.id)
    assert {:ok, _room} = Jidoka.leave_chat_room(@other, first.id)
    assert {:error, :room_not_found} = Jidoka.list_chat_messages(@other, first.id)
  end

  test "DM uniqueness uses the complete typed set for all participants" do
    fourth = {:agent, "owner"}
    participants = [@owner, @helper, @other, fourth]

    assert {:ok, first} = Jidoka.open_chat_dm(@owner, participants)
    assert {:ok, %{id: id}} = Jidoka.open_chat_dm(fourth, Enum.reverse(participants))
    assert id == first.id
    assert length(first.participants) == 4
    assert {:error, :membership_fixed} = Jidoka.leave_chat_room(@other, id)

    assert {:error, :invalid_dm_size} =
             Jidoka.open_chat_dm(@owner, [{:human, "fifth"} | participants])

    assert {:error, :caller_must_participate} =
             Jidoka.open_chat_dm({:human, "stranger"}, participants)

    assert {:error, :participant_not_granted} =
             Jidoka.open_chat_dm(@helper, [@helper, {:human, "stranger"}])

    assert {:ok, %{id: second_id}} = Jidoka.open_chat_dm(@helper, [@helper, fourth])
    assert second_id != id
    assert {:ok, %{id: ^second_id}} = Jidoka.get_chat_room(fourth, second_id)
  end

  test "a group accepts exactly 50 total participants" do
    members = for index <- 1..49, do: {:human, "member-#{index}"}
    assert {:ok, group} = Jidoka.create_chat_group(@owner, members)
    assert length(group.participants) == 50
    assert {:error, :room_full} = Jidoka.add_chat_member(@owner, group.id, @helper)

    assert {:ok, _room} = Jidoka.remove_chat_member(@owner, group.id, hd(members))

    assert {:ok, %{participants: participants}} =
             Jidoka.add_chat_member(@owner, group.id, @helper)

    assert length(participants) == 50
  end

  test "concurrent requests converge on one DM and one remaining group seat" do
    participants = [@owner, @helper, @other, {:agent, "third"}]

    dm_tasks = [
      Task.async(fn -> Jidoka.open_chat_dm(@owner, participants) end),
      Task.async(fn -> Jidoka.open_chat_dm(@other, Enum.reverse(participants)) end)
    ]

    assert [{:ok, %{id: id}}, {:ok, %{id: id}}] = Task.await_many(dm_tasks)

    members = for index <- 1..48, do: {:human, "member-#{index}"}
    assert {:ok, group} = Jidoka.create_chat_group(@owner, members, %{access: :open})

    tasks = [
      Task.async(fn -> Jidoka.join_chat_room(@other, group.id) end),
      Task.async(fn -> Jidoka.join_chat_room(@helper, group.id) end)
    ]

    assert [{:error, :room_full}, {:ok, %{participants: participants}}] =
             tasks |> Task.await_many() |> Enum.sort()

    assert length(participants) == 50
  end
end
