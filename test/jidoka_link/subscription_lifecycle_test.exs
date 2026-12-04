defmodule JidokaLinkTest.SubscriptionLifecycleTest do
  use ExUnit.Case, async: false

  import Mimic, only: [verify_on_exit!: 1]

  @moduletag :unit
  @principal {:human, "owner"}
  @room "room_main"

  setup :verify_on_exit!

  setup do
    Mimic.copy(Jidoka)
    Mimic.set_mimic_global()
    :ok
  end

  test "an event stream exits when its owner process exits" do
    test = self()

    owner =
      start_supervised!(
        {Task,
         fn ->
           {:ok, context} =
             JidokaLink.open_events(%{principal: {:human, "link-owner"}, grants: MapSet.new()})

           send(test, {:opened, context.event_stream})

           receive do
             :disconnect -> :ok
           end
         end}
      )

    assert_receive {:opened, stream}
    ref = Process.monitor(stream)
    send(owner, :disconnect)
    assert_receive {:DOWN, ^ref, :process, ^stream, :normal}
  end

  test "checks ownership and membership each time it reuses or delivers a subscription" do
    observer = self()

    Mimic.expect(Jidoka, :subscribe_chat, fn @principal, @room -> :ok end)
    Mimic.expect(Jidoka, :get_chat_room, 2, fn @principal, @room -> {:ok, %{}} end)

    Mimic.expect(Jidoka, :get_chat_room, fn @principal, @room ->
      {:error, :storage_unavailable}
    end)

    Mimic.expect(Jidoka, :get_chat_room, fn @principal, @room -> {:error, :room_not_found} end)

    Mimic.expect(Jidoka, :unsubscribe_chat, fn @principal, @room ->
      send(observer, :unsubscribed)
      :ok
    end)

    assert {:ok, context} = JidokaLink.open_events(access([@room]))
    %{event_stream: stream} = context

    assert {:ok, %{"subscription_id" => id}} = subscribe(context, @room)
    assert {:ok, %{"subscription_id" => ^id}} = subscribe(context, @room)

    stale = %{context | principal: {:human, "someone-else"}}
    assert {:error, %{"code" => "forbidden"}} = subscribe(stale, @room)
    assert {:error, :forbidden} = JidokaLink.close_events(stale)

    send(stream, {:chat_changed, @room})

    assert_receive {:jidoka_link_event, ^stream, _signal} = event
    assert {:ok, json} = JidokaLink.event_json(context, event)
    assert %{"data" => %{"room_id" => @room, "subscription_id" => ^id}} = JSON.decode!(json)
    assert :ignore = JidokaLink.event_json(%{context | event_stream: self()}, event)

    send(stream, :unrelated)
    send(stream, {:chat_changed, @room})
    send(stream, {:chat_changed, @room})
    assert_receive :unsubscribed
    refute_received {:jidoka_link_event, ^stream, _}

    assert :ok = JidokaLink.close_events(context)
    assert {:error, %{"code" => "forbidden"}} = subscribe(context, @room)
    assert :ok = JidokaLink.close_events(access([@room]))
  end

  test "caps simultaneous subscriptions and hides stream-only operations without a stream" do
    rooms = for number <- 1..65, do: "room_#{number}"
    access = access(rooms)
    assert {:ok, %{"items" => []}} = JidokaLink.catalog(access, {:search, "subscriptions"})
    assert {:ok, context} = JidokaLink.open_events(access)

    assert {:ok, %{"items" => items}} =
             JidokaLink.catalog(context, {:search, "subscriptions"})

    assert Enum.map(items, & &1["id"]) == ~w(subscriptions.subscribe subscriptions.unsubscribe)

    Mimic.expect(Jidoka, :subscribe_chat, 64, fn @principal, _id -> :ok end)

    handles =
      for room <- Enum.take(rooms, 64) do
        assert {:ok, %{"subscription_id" => handle}} = subscribe(context, room)
        handle
      end

    assert {:error, %{"code" => "subscription_limit"}} = subscribe(context, List.last(rooms))

    first_room = hd(rooms)
    Mimic.expect(Jidoka, :unsubscribe_chat, fn @principal, ^first_room -> :ok end)

    assert {:ok, %{"subscription_id" => _}} =
             JidokaLink.subscriptions(context, {:unsubscribe, hd(handles)})

    last_room = List.last(rooms)

    Mimic.expect(Jidoka, :subscribe_chat, fn @principal, ^last_room ->
      {:error, :room_not_found}
    end)

    assert {:error, %{"code" => "forbidden"}} = subscribe(context, last_room)
    assert :ok = JidokaLink.close_events(context)
  end

  defp access(rooms) do
    %{principal: @principal, grants: MapSet.new(rooms, &{"subscriptions.subscribe", &1})}
  end

  defp subscribe(context, room),
    do: JidokaLink.subscriptions(context, {:subscribe_room, "chat.changed", room})
end
