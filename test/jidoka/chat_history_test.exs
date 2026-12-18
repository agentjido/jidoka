defmodule Jidoka.ChatHistoryTest do
  use Jidoka.StorageCase, async: false

  alias Ecto.Adapters.SQL
  alias Jido.Chat.Message
  alias Jidoka.Chat.{AgentBinding, Domain, Room, RoomMessage}

  @ash_opts [domain: Domain, authorize?: false]
  @owner "owner"
  @agent {:agent, "helper"}
  @room "room_history"

  setup do
    create_room(@room)
    binding = create(AgentBinding, %{id: "binding", room_id: @room, agent_id: "helper"})
    %{binding: binding}
  end

  test "reads the old thread without including 1,001 unrelated room messages", %{binding: binding} do
    root = msg("root", :human, @owner, "Start the original discussion")
    earlier = msg("earlier", :agent, "helper", "Previous answer", reply_to_id: root.id)
    later = msg("parent", :human, @owner, "Follow up", reply_to_id: earlier.id)

    trigger =
      msg("trigger", :human, @owner, "Can you check?",
        reply_to_id: later.id,
        metadata: %{"mentions" => [%{"kind" => "agent", "id" => "helper"}]}
      )

    assert :ok = Jidoka.Chat.append_messages(@owner, @room, [root, earlier, later])

    4..1004
    |> Enum.chunk_every(100)
    |> Enum.each(fn batch ->
      rows =
        Enum.map(batch, fn sequence ->
          id = "noise-#{sequence}"

          %{
            id: id,
            room_id: @room,
            sequence: sequence,
            payload: Message.to_map(msg(id, :human, @owner, "Unrelated conversation")),
            occurred_at_ms: 0
          }
        end)

      result =
        Ash.bulk_create(rows, RoomMessage, :create, Keyword.put(@ash_opts, :return_errors?, true))

      assert result.status == :success, inspect(result.errors)
    end)

    assert :ok = Jidoka.Chat.append_messages(@owner, @room, [trigger])
    assert :ok = Jidoka.Chat.append_messages(@owner, @room, [trigger])

    assert {:ok, context} = Jidoka.read_chat_history(@agent, @room, {:context, trigger.id})
    assert context.thread_id == root.id
    assert context.trigger.id == trigger.id
    assert Enum.map(context.history, & &1.id) == [root.id, earlier.id, later.id]
    refute context.omitted?

    assert {:ok, first} = Jidoka.read_chat_history(@agent, @room, {:thread, root.id, [limit: 2]})
    assert Enum.map(first.messages, & &1.id) == [later.id, trigger.id]
    assert first.root.reply_count == 3
    assert first.root.last_activity_sequence == context.trigger.sequence

    assert {:ok, %{threads: [%{id: "root", reply_count: 3}]}} =
             Jidoka.read_chat_history(@agent, @room, {:threads, []})

    assert {:ok, %{threads: [%{id: "root", reply_count: 3}]}} =
             Jidoka.read_chat_history(@agent, @room, {:threads, [mine: true]})

    assert {:ok, second} =
             Jidoka.read_chat_history(@agent, @room, {:thread, root.id, [before: first.next]})

    assert Enum.map(second.messages, & &1.id) == [earlier.id]

    assert {:error, :invalid_history_cursor} =
             Jidoka.read_chat_history(@agent, @room, {:timeline, [before: first.next]})

    assert {:ok, %{messages: [%{id: "earlier"}]}} =
             Jidoka.read_chat_history(@agent, @room, {:activity, :authored, []})

    assert {:ok, %{messages: [%{id: "parent"}]}} =
             Jidoka.read_chat_history(@agent, @room, {:activity, :replies, []})

    assert {:ok, %{messages: [%{id: "trigger"}]}} =
             Jidoka.read_chat_history(@agent, @room, {:activity, :mentions, [thread_id: root.id]})

    assert {:ok,
            %{before: %{messages: [%{id: "earlier"}]}, after: %{messages: [%{id: "trigger"}]}}} =
             Jidoka.read_chat_history(@agent, @room, {:window, later.id, [limit: 1]})

    assert {:ok, action} = Jidoka.capability("jidoka/chat/read-history")
    assert action["kind"] == "action"

    assert {:ok, %{thread_id: "root"}} =
             Jido.Exec.run(
               Jidoka.Agents.Actions.ReadChatHistory,
               %{room_id: @room, message_id: trigger.id},
               %{agent_id: "helper"}
             )

    assert {:error, _reason} =
             Jido.Exec.run(Jidoka.Agents.Actions.ReadChatHistory, %{
               room_id: @room,
               message_id: trigger.id
             })

    assert {:error, :room_not_found} =
             Jidoka.read_chat_history("helper", @room, {:message, root.id})

    Ash.update!(binding, %{status: :removed}, Keyword.put(@ash_opts, :action, :update))

    assert {:error, :room_not_found} =
             Jidoka.read_chat_history(@agent, @room, {:thread, root.id, [before: first.next]})

    assert {:ok, %Message{thread_id: "root", reply_to_id: "parent"}} =
             Jidoka.read_chat_history(@owner, @room, {:message, trigger.id})

    if Jidoka.Storage.target() == :desktop do
      assert %{rows: rows} =
               SQL.query!(
                 Repo,
                 """
                 EXPLAIN QUERY PLAN SELECT id FROM jidoka_chat_messages
                 WHERE room_id = ? AND thread_id = ? AND sequence < ?
                 ORDER BY sequence DESC LIMIT 21
                 """,
                 [@room, root.id, context.trigger.sequence]
               )

      assert Enum.any?(rows, fn row ->
               String.contains?(List.last(row), "jidoka_chat_messages_thread_sequence_index")
             end)
    end
  end

  test "validates reply links and bounds the context for a large thread" do
    other = "room_other"
    create_room(other)

    root = msg("root", :human, @owner, "Topic")
    outside = Message.new(%{msg("outside", :human, @owner, "Other topic") | room_id: other})
    assert :ok = Jidoka.Chat.append_messages(@owner, @room, [root])
    assert :ok = Jidoka.Chat.append_messages(@owner, other, [outside])

    forged = msg("forged", :human, @owner, "Incorrect link", reply_to_id: outside.id)
    assert {:error, :invalid_reply} = Jidoka.Chat.append_messages(@owner, @room, [forged])

    old_answer = msg("old-answer", :agent, "helper", "An older decision", reply_to_id: root.id)
    other_root = msg("other-root", :human, @owner, "Second topic")

    other_answer =
      msg("second-answer", :agent, "helper", "A separate answer", reply_to_id: other_root.id)

    assert :ok =
             Jidoka.Chat.append_messages(@owner, @room, [old_answer, other_root, other_answer])

    replies =
      for n <- 1..25 do
        msg("reply-#{n}", :human, @owner, String.duplicate("∞", 400), reply_to_id: root.id)
      end

    assert :ok = Jidoka.Chat.append_messages(@owner, @room, replies)

    assert {:ok, context} = Jidoka.read_chat_history(@agent, @room, {:context, "reply-25"})
    assert context.omitted?
    assert length(context.history) <= 20
    assert Enum.sum(Enum.map(context.history, &byte_size(&1.text))) <= 4_000
    assert Enum.all?(context.history, &String.valid?(&1.text))
    assert Enum.any?(context.history, &(&1.id == root.id))
    assert Enum.any?(context.history, &(&1.id == old_answer.id))
    refute Enum.any?(context.history, &(&1.id == other_answer.id))

    assert {:ok, %{messages: [%{id: "second-answer"}]}} =
             Jidoka.read_chat_history(
               @agent,
               @room,
               {:activity, :authored, [thread_id: other_root.id]}
             )

    assert {:ok, %{messages: messages}} =
             Jidoka.read_chat_history(@agent, @room, {:thread, root.id, [before: context.older]})

    assert MapSet.disjoint?(MapSet.new(messages, & &1.id), MapSet.new(context.history, & &1.id))
  end

  defp create_room(id), do: create(Room, %{id: id, owner_user_id: @owner})

  defp create(resource, attrs),
    do: Ash.create!(resource, attrs, Keyword.put(@ash_opts, :action, :create))

  defp msg(id, kind, actor_id, content, attrs \\ []) do
    Message.new(
      Map.merge(
        %{id: id, room_id: @room, actor: %{id: actor_id, kind: kind}, content: content},
        Map.new(attrs)
      )
    )
  end
end
