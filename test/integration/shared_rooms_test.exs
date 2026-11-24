defmodule JidokaTest.Integration.SharedRoomsTest do
  use ExUnit.Case,
    async: false,
    parameterize: [%{transport: :in_process}, %{transport: :websocket}]

  alias JidokaTest.Integration.LinkClient

  @owner {:human, "shared-room-owner"}
  @agent_id "shared-room-client"

  setup tags do
    :ok = Jidoka.StorageCase.setup_sandbox(tags)
    context = %{principal: @owner, grants: MapSet.new([{"agents.create", @agent_id}])}

    assert {:ok, _agent} =
             JidokaLink.agents(context, {:create_blank, @agent_id, "Room client"})

    :ok
  end

  test "room discovery and actions respect membership and grants", %{transport: transport} do
    visible_room = create_room("Shared test room", :member)
    ungranted_room = create_room("Room with no action grants", :member)
    other_room = create_room("Room with no membership", :nonmember)

    grants =
      for room <- [visible_room, other_room],
          operation <- ~w(chat.rooms.get chat.history chat.post),
          do: {operation, room}

    {connection, _options} = connect(transport, [{"chat.rooms.list", @agent_id} | grants])
    [first, second] = Enum.sort([visible_room, ungranted_room])

    assert %{"rooms" => [%{"room_id" => ^first}], "next" => ^first} =
             result(connection, :query, "chat.rooms.list", %{"limit" => 1})

    assert %{"rooms" => [%{"room_id" => ^second}], "next" => nil} =
             result(connection, :query, "chat.rooms.list", %{"limit" => 1, "after" => first})

    assert %{
             "room_id" => ^visible_room,
             "title" => "Shared test room",
             "kind" => "group",
             "status" => "open",
             "participants" => participants
           } = result(connection, :query, "chat.rooms.get", %{"room_id" => visible_room})

    assert %{"kind" => "agent", "id" => @agent_id} in participants
    assert %{"kind" => "human", "id" => elem(@owner, 1)} in participants

    for {room_id, error} <- [{ungranted_room, "forbidden"}, {other_room, "room_not_found"}] do
      room = %{"room_id" => room_id}
      post = Map.merge(room, %{"text" => "Denied post", "retry_key" => "denied"})

      assert %{"code" => ^error} = request_error(connection, :query, "chat.rooms.get", room)
      assert %{"code" => ^error} = request_error(connection, :query, "chat.history", room)
      assert %{"code" => ^error} = request_error(connection, :command, "chat.post", post)
    end

    assert :ok = LinkClient.close(connection)
  end

  test "a room post wakes subscribers and saved history catches up after reconnect", %{
    transport: transport
  } do
    room_id = create_room("Conversation", :member)
    grants = Enum.map(~w(chat.history chat.post subscriptions.subscribe), &{&1, room_id})
    {connection, options} = connect(transport, [{"chat.rooms.list", "different-agent"} | grants])
    room = %{"room_id" => room_id}

    assert %{"code" => "forbidden"} = request_error(connection, :query, "chat.rooms.list", %{})

    assert %{"items" => []} =
             result(connection, :query, "catalog.search", %{"text" => "chat.rooms.list"})

    assert %{"subscription_id" => subscription_id} =
             result(connection, :command, "subscriptions.subscribe", %{
               "event" => "chat.changed",
               "target" => room_id
             })

    assert %{"messages" => [], "resume" => empty_cursor} =
             result(connection, :query, "chat.history", room)

    assert is_binary(empty_cursor)
    text = String.duplicate("A message to keep in full. ", 50)
    post = Map.merge(room, %{"text" => text, "retry_key" => "first"})

    assert %{"message_id" => first_id, "room_id" => ^room_id} =
             result(connection, :command, "chat.post", post)

    assert {:ok,
            %{
              "type" => "jidoka.link.event.chat.changed",
              "data" => %{"subscription_id" => ^subscription_id, "room_id" => ^room_id}
            }} = LinkClient.receive_event(connection)

    assert %{
             "direction" => "after",
             "messages" => [
               %{
                 "message_id" => ^first_id,
                 "author" => %{"kind" => "agent", "id" => @agent_id},
                 "text" => ^text,
                 "truncated" => false
               }
             ],
             "resume" => first_cursor
           } = result(connection, :query, "chat.history", Map.put(room, "after", empty_cursor))

    reply =
      Map.merge(room, %{
        "text" => "Thread reply",
        "retry_key" => "second",
        "reply_to_id" => first_id
      })

    assert %{"message_id" => reply_id} = result(connection, :command, "chat.post", reply)

    assert :ok = LinkClient.close(connection)
    assert {:ok, reconnected} = LinkClient.connect(options)
    assert %{"message_id" => ^first_id} = result(reconnected, :command, "chat.post", post)

    assert %{"code" => "message_conflict"} =
             request_error(reconnected, :command, "chat.post", Map.put(post, "text", "Changed"))

    assert %{
             "messages" => [
               %{"message_id" => ^reply_id, "thread_id" => ^first_id, "reply_to_id" => ^first_id}
             ],
             "next" => nil,
             "resume" => reply_cursor
           } = result(reconnected, :query, "chat.history", Map.put(room, "after", first_cursor))

    assert %{"messages" => [%{"message_id" => ^reply_id}], "next" => older_cursor} =
             result(reconnected, :query, "chat.history", Map.put(room, "limit", 1))

    assert is_binary(older_cursor)

    assert %{"messages" => [%{"message_id" => ^first_id}], "next" => nil} =
             result(reconnected, :query, "chat.history", Map.put(room, "before", older_cursor))

    assert %{"messages" => [], "resume" => ^reply_cursor} =
             result(reconnected, :query, "chat.history", Map.put(room, "after", reply_cursor))

    assert :ok = LinkClient.close(reconnected)
  end

  defp create_room(title, membership) do
    assert {:ok, %{id: room_id}} = JidokaLink.chat({:create_group, @owner, title})

    if membership == :member do
      assert {:ok, _room} = JidokaLink.chat({:add_agent, @owner, room_id, @agent_id})
    end

    room_id
  end

  defp connect(transport, grants) do
    context = %{principal: {:agent, @agent_id}, grants: MapSet.new(grants)}
    options = LinkClient.connection_options(transport, context)
    assert {:ok, connection} = LinkClient.connect(options)
    {connection, options}
  end

  defp result(connection, kind, operation, data) do
    assert %{"status" => "ok", "result" => result} = request(connection, kind, operation, data)
    result
  end

  defp request_error(connection, kind, operation, data) do
    assert %{"status" => "error", "error" => error} = request(connection, kind, operation, data)
    error
  end

  defp request(connection, kind, operation, data) do
    signal = LinkClient.signal(kind, operation, data)

    assert {:ok, [%{"linkreplyto" => id, "data" => reply}]} =
             LinkClient.batch(connection, [signal])

    assert id == signal.id
    reply
  end
end
