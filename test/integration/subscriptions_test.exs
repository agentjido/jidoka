defmodule JidokaTest.Integration.SubscriptionsTest do
  use ExUnit.Case,
    async: false,
    parameterize: [%{transport: :in_process}, %{transport: :websocket}]

  alias JidokaTest.Integration.LinkClient

  @client_id "subscription-client"
  @agent_id "subscription-target"
  @no_event_timeout 250

  setup tags do
    Jidoka.StorageCase.setup_sandbox(tags)
  end

  test "a room subscription requires membership and sends changes until removed", %{
    transport: transport
  } do
    owner = {:human, "subscription-owner"}
    owner_context = %{principal: owner, grants: MapSet.new([{"agents.create", @client_id}])}

    assert {:ok, _agent} =
             JidokaLink.agents(owner_context, {:create_blank, @client_id, "Room watcher"})

    assert {:ok, %{id: room_id}} = JidokaLink.chat({:create_group, owner, "Watched room"})
    assert {:ok, %{id: other_room}} = JidokaLink.chat({:create_group, owner, "Other room"})
    assert {:ok, _room} = JidokaLink.chat({:add_agent, owner, room_id, @client_id})

    context = %{
      principal: {:agent, @client_id},
      grants: MapSet.new([room_id, other_room], &{"subscriptions.subscribe", &1})
    }

    options = LinkClient.connection_options(transport, context)
    assert {:ok, connection} = LinkClient.connect(options)

    assert %{"status" => "error", "error" => %{"code" => "forbidden"}} =
             request(connection, :command, "subscriptions.subscribe", %{
               "event" => "chat.changed",
               "target" => other_room
             })

    watch = %{"event" => "chat.changed", "target" => room_id}
    subscription_id = subscribe(connection, watch)
    assert subscribe(connection, watch) == subscription_id

    post_room_message(owner, room_id, "first")

    assert_event(connection, "chat.changed", %{
      "room_id" => room_id,
      "subscription_id" => subscription_id
    })

    unsubscribe(connection, subscription_id)
    post_room_message(owner, room_id, "after unsubscribe")
    assert_no_event(connection)

    before_close = subscribe(connection, watch)
    assert before_close != subscription_id
    assert :ok = LinkClient.close(connection)
    assert {:ok, reconnected} = LinkClient.connect(options)

    post_room_message(owner, room_id, "before resubscribe")
    assert_no_event(reconnected)

    new_subscription = subscribe(reconnected, watch)
    assert new_subscription != before_close

    post_room_message(owner, room_id, "after reconnect")

    assert_event(reconnected, "chat.changed", %{
      "room_id" => room_id,
      "subscription_id" => new_subscription
    })

    assert :ok = LinkClient.close(reconnected)
  end

  test "a Turn subscription reports cancellation and leaves a saved outcome", %{
    transport: transport
  } do
    operations = ~w(agents.create chat.start chat.prompt chat.turn chat.cancel)

    context = %{
      principal: {:agent, @client_id},
      grants: MapSet.new(operations, &{&1, @agent_id})
    }

    options = LinkClient.connection_options(transport, context)
    assert {:ok, connection} = LinkClient.connect(options)

    assert %{"status" => "ok"} =
             request(connection, :command, "agents.create", %{
               "id" => @agent_id,
               "name" => "Turn target"
             })

    assert %{"status" => "ok", "result" => %{"room_id" => room_id}} =
             request(connection, :command, "chat.start", %{"agent_id" => @agent_id})

    turn = queue_turn(connection, room_id, "first")
    turn_id = turn["turn_id"]
    subscription_id = subscribe(connection, turn_watch(turn))

    assert %{"status" => "ok", "result" => %{"turn_id" => ^turn_id, "status" => "pending"}} =
             request(connection, :query, "chat.turn", turn)

    cancelled = %{"status" => "ok", "result" => %{"turn_id" => turn_id, "status" => "cancelled"}}
    assert request(connection, :command, "chat.cancel", turn) == cancelled

    assert_event(
      connection,
      "chat.turn.changed",
      Map.put(turn, "subscription_id", subscription_id)
    )

    silent_turn = queue_turn(connection, room_id, "second")
    unsubscribe(connection, subscribe(connection, turn_watch(silent_turn)))

    silent_outcome = put_in(cancelled, ["result", "turn_id"], silent_turn["turn_id"])
    assert request(connection, :command, "chat.cancel", silent_turn) == silent_outcome
    assert_no_event(connection)

    assert :ok = LinkClient.close(connection)
    assert {:ok, reconnected} = LinkClient.connect(options)
    assert request(reconnected, :query, "chat.turn", turn) == cancelled
    assert request(reconnected, :query, "chat.turn", silent_turn) == silent_outcome
    assert :ok = LinkClient.close(reconnected)
  end

  defp post_room_message(owner, room_id, text) do
    assert {:ok, _message} = JidokaLink.chat({:post, owner, room_id, %{text: text}, text})
  end

  defp queue_turn(connection, room_id, key) do
    target = %{"agent_id" => @agent_id, "room_id" => room_id}
    prompt = Map.merge(target, %{"text" => "Check the queued Turn.", "retry_key" => key})

    assert %{"status" => "ok", "result" => %{"turn_id" => turn_id}} =
             request(connection, :command, "chat.prompt", prompt)

    Map.put(target, "turn_id", turn_id)
  end

  defp turn_watch(%{"agent_id" => agent, "room_id" => room, "turn_id" => turn}) do
    %{"event" => "chat.turn.changed", "target" => agent, "room_id" => room, "turn_id" => turn}
  end

  defp subscribe(connection, data) do
    assert %{"status" => "ok", "result" => %{"subscription_id" => id}} =
             request(connection, :command, "subscriptions.subscribe", data)

    assert is_binary(id) and id != ""
    id
  end

  defp unsubscribe(connection, id) do
    assert %{"status" => "ok", "result" => %{"subscription_id" => ^id}} =
             request(connection, :command, "subscriptions.unsubscribe", %{"subscription_id" => id})
  end

  defp request(connection, kind, operation, data) do
    signal = LinkClient.signal(kind, operation, data)

    assert {:ok, [%{"linkreplyto" => id, "data" => reply}]} =
             LinkClient.batch(connection, [signal])

    assert id == signal.id
    reply
  end

  defp assert_event(connection, name, data) do
    type = "jidoka.link.event." <> name
    schema = "urn:jidoka:link:#{name}:1"

    assert {:ok, %{"type" => ^type, "dataschema" => ^schema, "data" => ^data}} =
             LinkClient.receive_event(connection)
  end

  defp assert_no_event(connection) do
    assert LinkClient.receive_event(connection, @no_event_timeout) == {:error, :event_timeout}
  end
end
