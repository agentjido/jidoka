defmodule Jidoka.Chat.NativeStorageUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Agent.Address
  alias Jido.Chat.Message
  alias Jido.Chat.Runtime.Room.{Declaration, HistoryRecord, Record}
  alias Jido.Chat.Runtime.Room.Membership, as: NativeMembership
  alias Jido.Chat.Runtime.Room.Plugin, as: RoomPlugin

  alias Jidoka.Chat.{
    Domain,
    Membership,
    NativeRoom,
    NativeRuntime,
    NativeStorage,
    Room,
    RoomMessage,
    RoomSettings
  }

  @room "room_review"
  @anchor "room_anchor"
  @time ~U[2026-12-01 08:00:00Z]
  @opts [domain: Domain, authorize?: false]
  @settings_opts [load: :room, not_found_error?: false] ++ @opts

  test "the native room, runtime, and storage refer to the same configuration" do
    assert {:ok, NativeRoom} = NativeRuntime.room_definition("jidoka/conversation")
    assert {NativeStorage, Domain} = NativeRuntime.storage()

    assert :ok =
             RoomPlugin.validate_durable_definition(NativeRoom, NativeRuntime)

    assert {:error, :unknown_room_definition} = NativeRuntime.room_definition("other")
  end

  test "uses stored room metadata and settings revision for the native room and declaration" do
    direct = settings(@room, :dm, :closed)
    expect(Ash, :get, 2, fn RoomSettings, @room, @settings_opts -> {:ok, direct} end)
    expect(Ash, :get, fn RoomSettings, "missing", @settings_opts -> {:ok, nil} end)

    assert {:ok,
            %Record{id: @room, kind: :direct, revision: 3, name: "Review", inserted_at: @time}} =
             NativeStorage.get_room(Domain, @room)

    assert {:ok,
            %Declaration{
              room_id: @room,
              definition_key: "jidoka/conversation",
              revision: 3,
              desired: :stopped
            }} =
             NativeStorage.get_room_declaration(Domain, @room)

    assert {:ok, nil} = NativeStorage.get_room(Domain, "missing")

    group = settings(@room, :group, :open)

    expect(Ash, :read, fn %Ash.Query{resource: RoomSettings, sort: [room_id: :asc]}, @opts ->
      {:ok, [group]}
    end)

    assert {:ok, [%Declaration{desired: :running}]} = NativeStorage.list_room_declarations(Domain)
  end

  test "uses room kind and a stable created-at and ID cursor for native room reads" do
    group = settings(@room, :group, :open)
    anchor = settings(@anchor, :group, :open)
    expect(Ash, :get, fn RoomSettings, @anchor, @settings_opts -> {:ok, anchor} end)

    expect(Ash, :read, fn %Ash.Query{resource: RoomSettings, filter: filter, limit: 1, sort: sort},
                          @opts ->
      assert [{_, :asc}, {:room_id, :asc}] = sort
      assert inspect(filter) =~ "inserted_at"
      assert inspect(filter) =~ @anchor
      assert inspect(filter) =~ "group"
      {:ok, [group]}
    end)

    assert {:ok, [%Record{kind: :group, id: @room}]} =
             NativeStorage.list_rooms(Domain, kind: :group, after: @anchor, limit: 1)

    expect(Ash, :get, fn RoomSettings, "missing", @settings_opts -> {:ok, nil} end)
    assert {:error, :invalid_room_cursor} = NativeStorage.list_rooms(Domain, after: "missing")

    expect(Ash, :read, fn %Ash.Query{resource: RoomSettings}, @opts -> {:error, :unavailable} end)
    assert {:error, :chat_storage_error} = NativeStorage.list_rooms(Domain, kind: :direct)
  end

  test "shapes and orders native memberships and uses their typed cursor" do
    agent = Address.new!(namespace: "jidoka", id: "reviewer")
    human = %Membership{room_id: @room, principal_key: "human:owner", active: true}
    reviewer = %{human | principal_key: "agent:reviewer"}
    removed = %{human | principal_key: "human:removed", active: false}
    expect(Jido, :agent_address, fn Jidoka.Jido, "reviewer" -> {:ok, agent} end)
    expect(Ash, :read, fn %Ash.Query{resource: Membership}, @opts -> {:ok, [human, reviewer]} end)
    assert {:ok, native} = NativeStorage.list_memberships(Domain, @room, status: :active)
    assert length(native) == 2
    assert Enum.map(native, & &1.member_key) == Enum.sort(Enum.map(native, & &1.member_key))
    encoded_agent = Address.to_map!(agent)

    assert Enum.any?(
             native,
             &match?(%NativeMembership{member: ^encoded_agent, status: :active}, &1)
           )

    assert Enum.any?(
             native,
             &match?(%NativeMembership{member: "human:owner", status: :active}, &1)
           )

    [first, second] = native
    second_key = second.member_key
    expect(Jido, :agent_address, fn Jidoka.Jido, "reviewer" -> {:ok, agent} end)
    expect(Ash, :read, fn %Ash.Query{resource: Membership}, @opts -> {:ok, [human, reviewer]} end)

    assert {:ok, [%NativeMembership{member_key: ^second_key}]} =
             NativeStorage.list_memberships(Domain, @room, after: first.member_key, limit: 1)

    expect(Ash, :read, fn %Ash.Query{resource: Membership}, @opts -> {:ok, [removed]} end)

    assert {:ok, [%NativeMembership{status: :revoked}]} =
             NativeStorage.list_memberships(Domain, @room, status: :revoked)

    expect(Ash, :read, fn %Ash.Query{resource: Membership}, @opts -> {:ok, [human]} end)
    human_key = Enum.find(native, &(&1.member == "human:owner")).member_key

    assert {:ok, %NativeMembership{member: "human:owner"}} =
             NativeStorage.get_membership(Domain, @room, human_key)
  end

  test "native history uses stored thread links, author, sequence, and mention identity" do
    message = record("post-7", 7, "root")
    room_address = address(@room, "chat")
    agent = address("reviewer", nil)

    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage, filter: filter}, @opts ->
      assert inspect(filter) =~ ~s(id == "post-7")
      assert inspect(filter) =~ @room
      {:ok, message}
    end)

    expect(Jido, :agent_address, fn Jidoka.Jido, @room, [partition: "chat"] ->
      {:ok, room_address}
    end)

    expect(Jido, :agent_address, fn Jidoka.Jido, "reviewer" -> {:ok, agent} end)

    assert {:ok,
            %HistoryRecord{
              room_id: @room,
              message_id: "post-7",
              sequence: 7,
              thread_id: "root",
              inserted_at: @time,
              signal: signal
            }} = NativeStorage.get_history(Domain, @room, "post-7")

    assert signal.id == "post-7"
    assert signal.data["sequence"] == 7
    assert signal.data["message"]["thread_id"] == "root"
    assert signal.data["message"]["reply_to_id"] == "root"
    assert signal.data["author"] == "human:owner"
    assert signal.data["mentions"] == [agent]
    assert signal.data["room"] == room_address
  end

  test "reads a thread before a cursor and returns the newest window in ascending order" do
    root = record("root", 1, nil)
    older = record("post-2", 2, "root")
    newer = record("post-3", 3, "root")
    anchor = record("post-4", 4, "root")
    room = address(@room, "chat")
    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, @opts -> {:ok, root} end)
    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, @opts -> {:ok, anchor} end)

    expect(Ash, :read, fn %Ash.Query{
                            resource: RoomMessage,
                            limit: 2,
                            sort: [sequence: :desc],
                            filter: filter
                          },
                          @opts ->
      assert inspect(filter) =~ ~s(thread_id == "root")
      assert inspect(filter) =~ ~r/sequence > (?:\e\[\d+m)?1/
      assert inspect(filter) =~ ~r/sequence < (?:\e\[\d+m)?4/
      {:ok, [newer, older]}
    end)

    expect(Jido, :agent_address, 2, fn Jidoka.Jido, @room, [partition: "chat"] -> {:ok, room} end)

    expect(Jido, :agent_address, 2, fn Jidoka.Jido, "reviewer" ->
      {:ok, address("reviewer", nil)}
    end)

    assert {:ok, [%HistoryRecord{sequence: 2}, %HistoryRecord{sequence: 3}]} =
             NativeStorage.list_history(Domain, @room,
               thread_id: "root",
               after: "root",
               before: "post-4",
               limit: 2
             )

    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, @opts -> {:ok, nil} end)

    assert {:error, :invalid_history_cursor} =
             NativeStorage.list_history(Domain, @room, after: "missing")
  end

  test "reports an empty history as sequence zero and maps unavailable storage" do
    for {stored, expected} <- [
          {{:ok, nil}, {:ok, 0}},
          {{:ok, record("post-4", 4, nil)}, {:ok, 4}},
          {{:error, :unavailable}, {:error, :chat_storage_error}}
        ] do
      expect(Ash, :read_one, fn %Ash.Query{
                                  resource: RoomMessage,
                                  limit: 1,
                                  sort: [sequence: :desc]
                                },
                                @opts ->
        stored
      end)

      assert NativeStorage.last_history_sequence(Domain, @room) == expected
    end
  end

  test "handles unavailable cursors and invalid records without returning a partial list" do
    expect(Ash, :get, fn RoomSettings, @anchor, @settings_opts -> {:error, :connection_lost} end)
    assert {:error, :chat_storage_error} = NativeStorage.list_rooms(Domain, after: @anchor)

    expect(Ash, :get, fn RoomSettings, @room, @settings_opts -> {:error, :connection_lost} end)
    assert {:error, :chat_storage_error} = NativeStorage.get_room(Domain, @room)

    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, @opts -> {:error, :offline} end)

    assert {:error, :chat_storage_error} =
             NativeStorage.list_history(Domain, @room, after: "anchor")

    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage, sort: [sequence: :asc]}, @opts ->
      {:ok, [record("post-1", 1, nil)]}
    end)

    expect(Jido, :agent_address, fn Jidoka.Jido, @room, [partition: "chat"] ->
      {:ok, address(@room, "chat")}
    end)

    expect(Jido, :agent_address, fn Jidoka.Jido, "reviewer" -> {:error, :missing_agent} end)
    assert {:error, :missing_agent} = NativeStorage.list_history(Domain, @room, [])
  end

  test "native writes cannot bypass the Jidoka Chat API" do
    assert {:error, :chat_api_required} = NativeStorage.insert_room(Domain, %{})
    assert {:error, :chat_api_required} = NativeStorage.update_room(Domain, @room, 1, %{})
    assert {:error, :chat_api_required} = NativeStorage.delete_room(Domain, @room, 1)
    assert {:error, :chat_api_required} = NativeStorage.insert_room_declaration(Domain, %{})

    assert {:error, :chat_api_required} =
             NativeStorage.update_room_declaration(Domain, @room, 1, %{})

    assert {:error, :chat_api_required} = NativeStorage.delete_room_declaration(Domain, @room, 1)
    assert {:error, :chat_api_required} = NativeStorage.insert_membership(Domain, %{})

    assert {:error, :chat_api_required} =
             NativeStorage.update_membership(Domain, @room, "owner", 1, %{})

    assert {:error, :chat_api_required} = NativeStorage.insert_history(Domain, %{})
  end

  defp settings(id, kind, status) do
    %RoomSettings{
      room_id: id,
      revision: 3,
      definition_key: "jidoka/conversation",
      kind: kind,
      room: %Room{id: id, title: "Review", inserted_at: @time, updated_at: @time, status: status}
    }
  end

  defp address(id, partition) do
    Address.new!(namespace: "jidoka", id: id, partition: partition)
  end

  defp record(id, sequence, root) do
    message =
      Message.new(%{
        id: id,
        room_id: @room,
        actor: %{kind: :human, id: "owner"},
        content: "Review this.",
        metadata: %{"mentions" => [%{"kind" => "agent", "id" => "reviewer"}]}
      })

    %RoomMessage{
      id: id,
      room_id: @room,
      sequence: sequence,
      inserted_at: @time,
      thread_id: root,
      reply_to_id: root,
      payload: Message.to_map(message)
    }
  end
end
