defmodule Jidoka.ChatRoomValidationTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.Chat.{Rooms, Search}

  @moduletag :unit
  @owner "owner"
  @owner_key "human:owner"

  test "normalizes human and Agent principals within their distinct length limits" do
    assert {:ok, @owner_key} = Rooms.principal(%{id: @owner})
    assert {:ok, @owner_key} = Rooms.principal(@owner)
    assert {:human, @owner} = Rooms.identity(@owner_key)

    agent = String.duplicate("a", 64)
    assert {:ok, "agent:" <> ^agent} = Rooms.principal({:agent, agent})
    assert {:agent, ^agent} = Rooms.identity("agent:" <> agent)

    for principal <- [
          {:human, String.duplicate("a", 37)},
          {:agent, agent <> "a"},
          {:agent, " scout"},
          {:agent, "scout\0"},
          {:human, <<255>>},
          {:human, ""},
          {:unknown, "scout"},
          nil
        ] do
      assert {:error, :invalid_chat_principal} = Rooms.principal(principal)
    end
  end

  test "rejects invalid memberships and room settings before the storage transaction" do
    members = [@owner, {:agent, "scout"}]

    for {kind, participants, attrs, reason} <- [
          {:dm, [@owner, @owner], %{}, :invalid_dm_size},
          {:dm, [{:agent, "one"}, {:agent, "two"}], %{}, :caller_must_participate},
          {:dm, members, %{access: :open}, :invalid_room},
          {:group, Enum.map(1..50, &"person-#{&1}"), %{}, :room_full},
          {:group, List.duplicate(@owner, 51), %{}, :room_full},
          {:group, [{:agent, ""}], %{}, :invalid_chat_principal},
          {:group, members, %{title: "  "}, :invalid_room},
          {:group, members, %{status: :archived}, :invalid_room},
          {:group, members, %{owner: "other"}, :invalid_room}
        ] do
      assert {:error, ^reason} = Rooms.create(kind, @owner, participants, attrs)
    end

    assert {:error, :invalid_room} = Rooms.start_conversation({:agent, "scout"}, "scout", "retry")

    assert {:error, :invalid_chat_principal} =
             Rooms.change("room", @owner, {:agent, ""}, {:join, :mentioned})
  end

  test "distinguishes a denied Agent invitation from a storage error" do
    for {reply, reason} <- [
          {{:ok, false}, :participant_not_granted},
          {{:error, :offline}, :chat_storage_error}
        ] do
      expect(Ash, :exists, fn query, _options ->
        assert query.resource == Jidoka.Chat.Membership
        reply
      end)

      assert {:error, ^reason} = Rooms.create(:group, {:agent, "scout"}, [@owner], %{})
    end
  end

  test "rejects invalid list queries, search filters and search cursors before storage" do
    for opts <- [[limit: 0], [after: String.duplicate("x", 256)], [agent_id: ""], [extra: 1]] do
      assert {:error, :invalid_room_query} = Rooms.list(@owner_key, opts)
    end

    for {terms, opts, reason} <- [
          {"...", [], :invalid_chat_search},
          {<<255>>, [], :invalid_chat_search},
          {"notes", [thread_id: ""], :invalid_chat_search},
          {"notes", [author: {:agent, ""}], :invalid_chat_search},
          {"notes", [since: 10, until: 10], :invalid_chat_search},
          {"notes", [since: -1], :invalid_chat_search},
          {"notes", [limit: 21], :invalid_chat_search},
          {"notes", [before: "!"], :invalid_history_cursor},
          {"notes", [before: Base.url_encode64(~s(["other-room",1]), padding: false)],
           :invalid_history_cursor},
          {"notes", [before: 4], :invalid_history_cursor}
        ] do
      assert {:error, ^reason} = Search.read("room", terms, opts)
    end
  end
end
