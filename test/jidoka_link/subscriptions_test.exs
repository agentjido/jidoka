defmodule JidokaLinkTest.SubscriptionsTest do
  use Jidoka.StorageCase, async: false

  import ExUnit.CaptureLog

  alias Jido.Signal

  test "a stream owns its handles and applies outbound middleware to Chat events" do
    owner = {:human, "link-owner"}
    assert {:ok, %{id: room}} = JidokaLink.chat({:create_group, owner, "Link events"})
    auth = %{principal: owner, grants: MapSet.new([{"subscriptions.subscribe", room}])}
    assert {:ok, first} = JidokaLink.open_events(auth)
    assert {:ok, second} = JidokaLink.open_events(auth)

    subscribe = request("subscribe", %{"target" => room, "event" => "chat.changed"})
    assert %{"status" => "error", "error" => %{"code" => "forbidden"}} = call(auth, subscribe)
    assert %{"result" => %{"subscription_id" => id}} = call(first, subscribe)
    assert %{"result" => %{"subscription_id" => ^id}} = call(first, subscribe)

    unsubscribe = request("unsubscribe", %{"subscription_id" => id})
    assert %{"status" => "ok"} = call(second, unsubscribe)

    level = Logger.level()
    Logger.configure(level: :debug)
    stream = first.event_stream

    logs =
      try do
        capture_log(fn ->
          assert {:ok, _post} = JidokaLink.chat({:post, owner, room, %{text: "One"}, "one"})

          assert_receive {:jidoka_link_event, ^stream,
                          %Signal{
                            type: "jidoka.link.event.chat.changed",
                            data: %{"room_id" => ^room, "subscription_id" => ^id}
                          }}
        end)
      after
        Logger.configure(level: level)
      end

    assert logs =~ ~s(JidokaLink outbound type="jidoka.link.event.chat.changed")
    assert %{"status" => "ok"} = call(first, unsubscribe)
    assert %{"status" => "ok"} = call(first, unsubscribe)
    assert {:ok, _post} = JidokaLink.chat({:post, owner, room, %{text: "Two"}, "two"})
    refute_receive {:jidoka_link_event, ^stream, _event}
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

  defp request(operation, data) do
    Signal.new!("jidoka.link.command.subscriptions.#{operation}", data,
      source: "/link-test",
      dataschema: "urn:jidoka:link:subscriptions.#{operation}:1"
    )
  end

  defp call(context, signal) do
    assert {:ok, %Signal{data: data}} = JidokaLink.handle(context, signal)
    data
  end
end
