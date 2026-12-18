defmodule Jidoka.Chat.StorageTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  Mimic.copy(Ash.DataLayer)

  alias Jido.Agent.Address
  alias Jido.Chat.Message
  alias Jidoka.Chat.{Domain, MessageMention, Room, RoomMessage, Storage}

  @room "room_review"
  @opts [domain: Domain, authorize?: false, not_found_error?: false]

  test "translates stored payloads to Chat messages and preserves an absent message" do
    message = message("post-1", "First")

    expect(Ash, :get, fn RoomMessage, "post-1", @opts ->
      {:ok, %RoomMessage{payload: Message.to_map(message)}}
    end)

    assert {:ok, ^message} = Storage.get_message(Domain, "post-1")

    expect(Ash, :get, fn RoomMessage, "missing", @opts -> {:ok, nil} end)
    assert {:ok, nil} = Storage.get_message(Domain, "missing")

    expect(Ash, :get, fn RoomMessage, "post-1", @opts -> {:error, :database_unavailable} end)
    assert {:error, :chat_storage_error} = Storage.get_message(Domain, "post-1")
    assert {:error, :invalid_message_id} = Storage.get_message(Domain, "")
  end

  test "lists Chat messages in transcript order and forwards a requested limit" do
    first = message("post-1", "First")
    second = message("post-2", "Second")

    expect(Ash, :read, fn query, opts ->
      assert %Ash.Query{resource: RoomMessage, limit: 2, sort: [sequence: :asc, id: :asc]} = query
      assert opts == [domain: Domain, authorize?: false]

      {:ok, Enum.map([first, second], &%RoomMessage{payload: Message.to_map(&1)})}
    end)

    assert {:ok, [^first, ^second]} = Storage.list_messages(Domain, @room, limit: 2)

    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage, limit: nil}, _opts ->
      {:error, :database_unavailable}
    end)

    assert {:error, :chat_storage_error} = Storage.list_messages(Domain, @room)
    assert {:error, :invalid_limit} = Storage.list_messages(Domain, @room, limit: 0)
    assert {:error, :invalid_options} = Storage.list_messages(Domain, "", [])
  end

  test "returns a prior append for the same payload and rejects a different payload with the same ID" do
    original = message("post-1", "Original")
    changed = message("post-1", "Changed")
    record = %RoomMessage{payload: Message.to_map(original)}

    expect(Ash, :get, 2, fn RoomMessage, "post-1", @opts -> {:ok, record} end)

    assert {:ok, ^original} = Storage.append_message(Domain, original)
    assert {:error, :message_conflict} = Storage.append_message(Domain, changed)
    assert {:error, :invalid_message} = Storage.append_message(Domain, %{})
  end

  test "creates default room metadata and protects the stored record against conflicting replay" do
    attrs = %{id: @room, owner_user_id: "owner"}
    expected = Map.merge(attrs, %{title: "New room", status: :open, metadata: %{}})
    record = struct!(Room, expected)

    expect(Ash, :get, fn Room, @room, @opts -> {:ok, nil} end)

    expect(Ash, :create, fn changeset, opts ->
      assert %Ash.Changeset{resource: Room, attributes: attributes} = changeset
      assert Map.take(attributes, Map.keys(expected)) == expected
      assert opts == [domain: Domain, authorize?: false]
      {:ok, record}
    end)

    assert {:ok, ^expected} = Storage.put_room(Domain, attrs)

    expect(Ash, :get, 3, fn Room, @room, @opts -> {:ok, record} end)
    assert {:ok, ^expected} = Storage.get_room(Domain, @room)
    assert {:ok, ^expected} = Storage.put_room(Domain, attrs)

    assert {:error, :storage_conflict} =
             Storage.put_room(Domain, %{attrs | owner_user_id: "other"})

    assert {:error, :invalid_room} = Storage.put_room(Domain, %{attrs | owner_user_id: ""})
  end

  test "preserves the order and type of members and skips identical updates" do
    agent = Address.new!(namespace: "jidoka", id: "agent")
    members = ["owner", agent]
    empty = %Room{id: @room, members: %{}}

    encoded = %{
      "items" => [
        %{"kind" => "local", "id" => "owner"},
        %{"kind" => "agent", "ref" => Address.to_map!(agent)}
      ]
    }

    updated = %{empty | members: encoded}

    expect(Ash, :get, fn Room, @room, @opts -> {:ok, empty} end)

    expect(Ash, :update, fn %Ash.Changeset{resource: Room, attributes: attrs}, opts ->
      assert attrs.members == encoded
      assert opts == [domain: Domain, authorize?: false, atomic_upgrade?: false]
      {:ok, updated}
    end)

    assert {:ok, ^members} = Storage.put_members(Domain, @room, members)

    expect(Ash, :get, 2, fn Room, @room, @opts -> {:ok, updated} end)
    assert {:ok, ^members} = Storage.put_members(Domain, @room, members)
    assert {:ok, ^members} = Storage.get_members(Domain, @room)

    assert {:error, :invalid_members} = Storage.put_members(Domain, @room, ["owner", "owner"])
    assert {:error, :invalid_members} = Storage.put_members(Domain, @room, [""])

    expect(Ash, :get, 3, fn Room, "missing", @opts -> {:ok, nil} end)
    assert {:ok, nil} = Storage.get_room(Domain, "missing")
    assert {:ok, []} = Storage.get_members(Domain, "missing")
    assert {:error, :room_not_found} = Storage.put_members(Domain, "missing", members)
  end

  test "assigns the next sequence, typed author, and mention index to a new message" do
    posted_at = ~U[2026-12-01 08:00:00.000Z]

    incoming =
      "post-8"
      |> message("Read this")
      |> Map.merge(%{
        timestamp: DateTime.to_iso8601(posted_at),
        metadata: %{"mentions" => [%{"kind" => "agent", "id" => "reviewer"}]}
      })

    if Jidoka.Storage.target() == :desktop do
      expect(Jidoka.Storage, :repo, fn -> __MODULE__ end)
    end

    expect(Ash, :get, fn RoomMessage, "post-8", @opts -> {:ok, nil} end)

    expect(Ash, :read!, fn query, opts ->
      assert %Ash.Query{resource: RoomMessage, sort: [sequence: :desc], limit: 1} = query
      assert opts == [domain: Domain, authorize?: false]
      [%RoomMessage{sequence: 7}]
    end)

    expect(Ash, :transact, fn [RoomMessage, MessageMention], body -> {:ok, body.()} end)

    expect(Ash, :create, fn RoomMessage, attrs, opts ->
      assert %{
               id: "post-8",
               room_id: @room,
               sequence: 8,
               search_text: "Read this",
               author_key: "human:owner",
               thread_id: nil
             } = attrs

      assert attrs.occurred_at_ms == DateTime.to_unix(posted_at, :millisecond)
      assert attrs.payload == Message.to_map(incoming)
      assert opts == [action: :create, domain: Domain, authorize?: false]
      {:ok, struct!(RoomMessage, attrs)}
    end)

    expect(Ash, :create, fn MessageMention, attrs, _opts ->
      assert attrs == %{
               room_id: @room,
               sequence: 8,
               message_id: "post-8",
               principal_key: "agent:reviewer"
             }

      {:ok, struct!(MessageMention, attrs)}
    end)

    assert {:ok, ^incoming} = Storage.append_message(Domain, incoming)
  end

  test "returns storage command results in their submitted order" do
    room = %{id: @room, owner_user_id: "owner", title: "Review", status: :open, metadata: %{}}
    record = struct!(Room, room)
    post = message("post-1", "Original")
    payload = %RoomMessage{payload: Message.to_map(post)}

    expect(Ash, :transact, fn [Room, RoomMessage, MessageMention], body, [timeout: 15_000] ->
      {:ok, body.()}
    end)

    expect(Ash, :get, fn Room, @room, @opts -> {:ok, record} end)
    expect(Ash, :get, fn Room, @room, @opts -> {:ok, record} end)
    expect(Ash, :get, fn RoomMessage, "post-1", @opts -> {:ok, payload} end)

    commands = [{:put_room, room}, {:put_members, @room, []}, {:append_message, post}]
    assert {:ok, [^room, [], ^post]} = Storage.commit(Domain, commands)
    assert {:error, :invalid_storage_command} = Storage.commit(Domain, :put_room)
  end

  test "rolls back a rejected batch and distinguishes a later adapter failure" do
    resources = [Room, RoomMessage, MessageMention]
    post = message("never-read", "Should not run")
    reject(&Ash.get/3)

    expect(Ash, :transact, fn ^resources, body, [timeout: 15_000] ->
      assert catch_throw(body.()) == {:rollback, :invalid_storage_command}
      {:error, :adapter_wrapped_error}
    end)

    expect(Ash.DataLayer, :rollback, fn ^resources, :invalid_storage_command ->
      throw({:rollback, :invalid_storage_command})
    end)

    assert {:error, :invalid_storage_command} =
             Storage.commit(Domain, [{:not_supported, nil}, {:append_message, post}])

    expect(Ash, :transact, fn ^resources, _body, [timeout: 15_000] ->
      {:error, :connection_lost}
    end)

    assert {:error, :chat_storage_error} = Storage.commit(Domain, [{:append_message, post}])
  end

  test "maps rejected and raised adapter errors to a stable result" do
    attrs = %{id: @room, owner_user_id: "owner"}

    reads = [
      fn -> Storage.put_room(Domain, attrs) end,
      fn -> Storage.get_room(Domain, @room) end,
      fn -> Storage.put_members(Domain, @room, ["owner"]) end,
      fn -> Storage.get_members(Domain, @room) end,
      fn -> Storage.append_message(Domain, message("post-1", "Review")) end
    ]

    for read <- reads do
      expect(Ash, :get, fn _resource, _id, @opts -> {:error, :connection_lost} end)
      assert {:error, :chat_storage_error} = read.()

      expect(Ash, :get, fn _resource, _id, @opts -> raise "private adapter detail" end)
      assert {:error, :chat_storage_error} = read.()
    end

    assert {:error, :invalid_room} = Storage.put_room(Domain, nil)
    assert {:error, :invalid_room_id} = Storage.get_room(Domain, nil)
    assert {:error, :invalid_room_id} = Storage.get_members(Domain, "")
    assert {:error, :invalid_members} = Storage.put_members(Domain, @room, nil)
  end

  def insert_all("jidoka_chat_search", entries) do
    assert entries == [
             %{message_id: "post-8", room_id: @room, sequence: 8, term: "read"},
             %{message_id: "post-8", room_id: @room, sequence: 8, term: "this"}
           ]

    {length(entries), nil}
  end

  defp message(id, text) do
    Message.new(%{
      id: id,
      room_id: @room,
      actor: %{kind: :human, id: "owner"},
      content: text
    })
  end
end
