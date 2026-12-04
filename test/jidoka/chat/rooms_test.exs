defmodule Jidoka.Chat.RoomsUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.Chat
  alias Jidoka.Chat.{AgentBinding, Domain, Membership, Room, Rooms, RoomSettings, Store}

  @id "room-review"
  @owner "human:owner"
  @guest "human:guest"
  @agent "agent:reviewer"
  @opts [domain: Domain, authorize?: false]

  test "creates a private conversation with a stable ID and an automatic Agent reply policy" do
    transact(2)
    room = room()
    settings = settings(kind: :dm, participants: %{"keys" => [@agent, @owner]})
    members = [member(@agent, response_policy: :always), member(@owner)]

    expect(Ash, :get, fn RoomSettings, "room_dm_" <> _, opts ->
      assert opts[:not_found_error?] == false
      {:ok, nil}
    end)

    expect(Ash, :create, 4, fn
      Room,
      %{id: "room_dm_" <> _ = id, owner_user_id: "owner", title: "Direct message", status: :open},
      opts ->
        assert opts[:action] == :create
        {:ok, %{room | id: id, title: "Direct message"}}

      RoomSettings,
      %{
        room_id: "room_dm_" <> _ = id,
        kind: :dm,
        owner_key: @owner,
        participants: %{"keys" => [@agent, @owner]},
        access: :invite_only
      },
      _ ->
        {:ok, %{settings | room_id: id}}

      Membership,
      %{room_id: "room_dm_" <> _, principal_key: @agent, response_policy: :always},
      _ ->
        {:ok, hd(members)}

      Membership,
      %{room_id: "room_dm_" <> _, principal_key: @owner, response_policy: :manual},
      _ ->
        {:ok, List.last(members)}
    end)

    members_read(members)

    assert {:ok,
            %{
              id: "room_dm_" <> _ = id,
              kind: :dm,
              direct_agent_id: "reviewer",
              owner: {:human, "owner"},
              agents: [%{agent_id: "reviewer", response_policy: :always}]
            }} = Chat.start_conversation("owner", "reviewer", "retry-1")

    expect(Ash, :get, 5, fn
      RoomSettings, ^id, _opts -> {:ok, %{settings | room_id: id}}
      Room, ^id, _opts -> {:ok, %{room | id: id}}
      Membership, %{room_id: ^id, principal_key: @owner}, _opts -> {:ok, List.last(members)}
    end)

    members_read(members)
    assert {:ok, %{id: ^id}} = Chat.start_conversation("owner", "reviewer", "retry-2")

    assert {:error, :invalid_room} =
             Chat.start_conversation({:agent, "reviewer"}, "reviewer", nil)
  end

  test "an Agent needs an active shared room before inviting a participant" do
    for {lookup, error} <- [
          {{:ok, false}, :participant_not_granted},
          {{:error, :database_unavailable}, :chat_storage_error}
        ] do
      expect(Ash, :exists, fn %Ash.Query{resource: Membership, filter: filter}, @opts ->
        assert inspect(filter) =~ @agent
        assert inspect(filter) =~ @guest
        lookup
      end)

      assert {:error, ^error} = Jidoka.create_chat_group({:agent, "reviewer"}, ["guest"], %{})
    end

    expect(Ash, :exists, fn %Ash.Query{resource: Membership}, @opts -> {:ok, true} end)
    transact(1)
    expect(Ash, :get, fn RoomSettings, "room_" <> _, _opts -> {:ok, nil} end)

    expect(Ash, :create, 4, fn
      Room, %{id: id, owner_user_id: "agent-only", title: "Planning"}, _opts ->
        {:ok, %{room() | id: id}}

      RoomSettings, %{room_id: id, kind: :group, owner_key: @agent, participants: %{}}, _opts ->
        {:ok, settings(room_id: id, owner_key: @agent)}

      Membership, %{principal_key: @agent, response_policy: :mentioned}, _opts ->
        {:ok, member(@agent)}

      Membership, %{principal_key: @guest, response_policy: :manual}, _opts ->
        {:ok, member(@guest)}
    end)

    members_read([member(@agent, response_policy: :mentioned), member(@guest)])

    assert {:ok,
            %{kind: :group, owner: {:agent, "reviewer"}, owner_user_id: nil, direct_agent_id: nil}} =
             Jidoka.create_chat_group({:agent, "reviewer"}, ["guest"], %{title: "Planning"})
  end

  test "managed room access follows current membership and closing blocks new posts" do
    managed_room = room()
    expect_room()
    expect_settings()
    expect_member(@guest, member(@guest))
    assert {:ok, ^managed_room} = Rooms.access(@id, @guest)

    expect_room()
    expect_settings()
    expect_member(@guest, member(@guest, active: false))
    assert {:error, :room_not_found} = Rooms.access(@id, @guest)

    expect_room(%{managed_room | status: :closed})
    assert {:error, :room_not_found} = Rooms.lock_for_post(@id, @owner)

    expect_room()
    expect_settings(settings(kind: :dm, participants: %{"keys" => [@agent, @owner]}))
    expect_member(@owner, member(@owner))
    assert {:ok, ^managed_room} = Rooms.lock_for_prompt(@id, @owner, "reviewer")

    expect_room()
    expect_settings(settings(kind: :dm, participants: %{"keys" => ["agent:another", @owner]}))
    assert {:error, :room_not_found} = Rooms.lock_for_prompt(@id, @owner, "reviewer")
  end

  test "legacy rooms use the recorded owner or the active Agent binding" do
    expect_room()
    expect_settings(nil)

    expect(Store, :list_bindings, fn @id ->
      {:ok, [%AgentBinding{agent_id: "reviewer", status: :active, response_policy: :mentioned}]}
    end)

    assert {:ok, %{kind: :legacy, agents: [%{agent_id: "reviewer", status: :active}]}} =
             Jidoka.get_chat_room("owner", @id)

    for {binding, expected} <- [
          {{:ok, true}, {:ok, room()}},
          {{:ok, false}, {:error, :room_not_found}},
          {{:error, :chat_storage_error}, {:error, :chat_storage_error}}
        ] do
      expect_room()
      expect_settings(nil)
      expect(Store, :active_agent?, fn @id, "reviewer" -> binding end)
      assert Rooms.access(@id, @agent) == expected
    end

    expect_room()
    expect_settings(nil)
    assert {:error, :room_not_found} = Rooms.access(@id, @guest)
    assert {:error, :room_not_found} = Jidoka.get_chat_room("owner", "")
  end

  test "only the room owner can change its settings and the revision must match" do
    transact(3)

    stub(Ash, :get, fn
      Room, @id, _opts -> {:ok, room()}
      RoomSettings, @id, _opts -> {:ok, settings(revision: 5)}
      Membership, %{room_id: @id, principal_key: @owner}, _opts -> {:ok, member(@owner)}
    end)

    assert {:error, :room_not_found} =
             Jidoka.update_chat_room("guest", @id, 5, %{title: "Unknown"})

    assert {:error, :revision_conflict} =
             Jidoka.update_chat_room("owner", @id, 4, %{title: "Stale"})

    expect(Ash, :update, 2, fn
      %Room{id: @id} = room, %{title: "New title", status: :closed}, [action: :update] ++ @opts ->
        {:ok, %{room | title: "New title", status: :closed}}

      %RoomSettings{revision: 5} = settings, %{access: :invite_only, revision: 6}, _opts ->
        {:ok, %{settings | revision: 6}}
    end)

    members_read([member(@owner)])
    members_read([member(@owner)])

    expect(Phoenix.PubSub, :broadcast, fn Jidoka.PubSub,
                                          "chat:" <> @id <> ":" <> @owner,
                                          {:chat_changed, @id} ->
      :ok
    end)

    assert {:ok, %{title: "New title", status: :closed, revision: 6, access: :invite_only}} =
             Jidoka.update_chat_room("owner", @id, 5, %{title: "New title", status: :closed})
  end

  test "an open group permits self-join but reserves policy changes for the owner" do
    transact(4)

    stub(Ash, :get, fn
      Room, @id, _opts -> {:ok, room()}
      RoomSettings, @id, _opts -> {:ok, settings(access: :open)}
      Membership, %{room_id: @id, principal_key: @guest}, _opts -> {:ok, nil}
      Membership, %{room_id: @id, principal_key: @agent}, _opts -> {:ok, member(@agent)}
    end)

    assert {:error, :room_not_found} = Jidoka.add_chat_member("guest", @id, "guest", :always)
    assert {:error, :room_not_found} = Jidoka.leave_chat_room("owner", @id)

    members_read([member(@owner)])

    expect(Ash, :create, fn Membership,
                            %{room_id: @id, principal_key: @guest, response_policy: :manual},
                            _opts ->
      {:ok, member(@guest)}
    end)

    members_read([member(@guest), member(@owner)])

    assert {:ok, %{participants: [%{principal: {:human, "guest"}}, _]}} =
             Jidoka.join_chat_room("guest", @id)

    expect(Ash, :update, fn %Membership{principal_key: @agent},
                            %{response_policy: :always},
                            _opts ->
      {:ok, member(@agent, response_policy: :always)}
    end)

    members_read([member(@agent, response_policy: :always), member(@owner)])

    assert {:ok, %{agents: [%{agent_id: "reviewer", response_policy: :always}]}} =
             Rooms.change(@id, "owner", {:agent, "reviewer"}, {:join, :always})
  end

  test "rejoining restores an inactive record and leaving revokes it" do
    transact(2)

    stub(Ash, :get, fn
      Room, @id, _opts ->
        {:ok, room()}

      RoomSettings, @id, _opts ->
        {:ok, settings()}

      Membership, %{room_id: @id, principal_key: @agent}, _opts ->
        {:ok, member(@agent, active: false)}
    end)

    members_read([member(@owner)])

    expect(Ash, :update, fn %Membership{active: false} = entry,
                            %{active: true, response_policy: :mentioned},
                            _opts ->
      {:ok, %{entry | active: true, response_policy: :mentioned}}
    end)

    members_read([member(@agent, response_policy: :mentioned), member(@owner)])

    assert {:ok, %{agents: [%{agent_id: "reviewer", response_policy: :mentioned}]}} =
             Rooms.change(@id, "owner", {:agent, "reviewer"}, {:join, nil})

    expect(Ash, :update, fn %Membership{principal_key: @agent} = entry, %{active: false}, _opts ->
      {:ok, %{entry | active: false}}
    end)

    members_read([member(@owner)])

    expect(Phoenix.PubSub, :broadcast, fn Jidoka.PubSub,
                                          "chat:" <> @id <> ":" <> @agent,
                                          {:chat_changed, @id} ->
      :ok
    end)

    assert {:ok, %{agents: []}} = Jidoka.remove_chat_member("owner", @id, {:agent, "reviewer"})
  end

  test "a full group rejects a new member and direct message membership is fixed" do
    transact(2)
    expect_room()
    expect_settings()
    expect_member(@guest, nil)
    members_read(for n <- 1..50, do: member("human:person-#{n}"))

    assert {:error, :room_full} = Rooms.change(@id, "owner", "guest", {:join, nil})

    expect_room()
    expect_settings(settings(kind: :dm, participants: %{"keys" => [@agent, @owner]}))
    expect_member(@owner, member(@owner))
    assert {:error, :membership_fixed} = Rooms.change(@id, "owner", "guest", {:join, nil})
  end

  test "lists managed and legacy rooms once and supplies a continuation key" do
    current = room()
    later = %{room() | id: "z-room"}

    expect(Ash, :read, fn %Ash.Query{resource: Membership, limit: 2}, @opts ->
      {:ok, [%Membership{room: later}, %Membership{room: current}]}
    end)

    expect(Ash, :read, fn %Ash.Query{resource: Room, limit: 2}, @opts -> {:ok, [current]} end)
    expect_settings()
    expect_member(@owner, member(@owner))
    members_read([member(@owner)])

    assert {:ok, %{rooms: [%{id: @id, owner: {:human, "owner"}}], next: @id}} =
             Jidoka.list_chat_rooms("owner", limit: 1)

    expect(Ash, :read, fn %Ash.Query{resource: Membership, filter: filter}, @opts ->
      assert inspect(filter) =~ @agent
      {:ok, []}
    end)

    assert {:ok, %{rooms: [], next: nil}} =
             Jidoka.list_chat_rooms("owner", agent_id: "reviewer", after: @id)

    expect(Ash, :read, fn %Ash.Query{resource: Membership}, @opts -> {:ok, []} end)

    expect(Ash, :read, fn %Ash.Query{resource: AgentBinding}, @opts ->
      {:ok, [%AgentBinding{room: current}]}
    end)

    expect_settings(nil)
    expect(Store, :active_agent?, fn @id, "reviewer" -> {:ok, false} end)
    assert {:ok, %{rooms: [], next: nil}} = Jidoka.list_chat_rooms({:agent, "reviewer"})
  end

  defp transact(times) do
    expect(Ash, :transact, times, fn [Room], operation ->
      case operation.() do
        {:ok, _} = result -> {:ok, result}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  defp expect_room(record \\ room()) do
    expect(Ash, :get, fn Room, @id, opts ->
      assert opts[:not_found_error?] == false
      {:ok, record}
    end)
  end

  defp expect_settings(record \\ settings()) do
    expect(Ash, :get, fn RoomSettings, @id, _opts -> {:ok, record} end)
  end

  defp expect_member(key, record) do
    expect(Ash, :get, fn Membership, %{room_id: @id, principal_key: ^key}, _opts ->
      {:ok, record}
    end)
  end

  defp members_read(records) do
    expect(Ash, :read, fn %Ash.Query{resource: Membership, sort: [principal_key: :asc]}, @opts ->
      {:ok, records}
    end)
  end

  defp room, do: %Room{id: @id, owner_user_id: "owner", status: :open, title: "Review"}

  defp settings(attrs \\ []),
    do:
      struct!(
        %RoomSettings{
          room_id: @id,
          owner_key: @owner,
          kind: :group,
          access: :invite_only,
          revision: 1,
          participants: %{}
        },
        attrs
      )

  defp member(key, attrs \\ []),
    do:
      struct!(
        %Membership{room_id: @id, principal_key: key, active: true, response_policy: :manual},
        attrs
      )
end
