defmodule JidokaWeb.LinkSocketTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jido.Signal.Codec
  alias JidokaWeb.LinkSocket

  @token String.duplicate("s", 32)

  test "a WebSocket exchanges Link Signals and authorizes Chat subscriptions" do
    actor = {:human, "link-owner"}
    agent = "socket-agent"
    context = %{principal: actor, grants: MapSet.new([{"agents.create", agent}])}
    assert {:ok, _definition} = JidokaLink.agents(context, {:create_blank, agent, "Socket Agent"})
    assert {:ok, %{id: room}} = JidokaLink.chat({:create_group, actor, "Socket room"})
    assert {:ok, %{id: hidden}} = JidokaLink.chat({:create_group, actor, "Hidden room"})
    assert {:ok, _room} = JidokaLink.chat({:add_agent, actor, room, agent})

    previous = Application.fetch_env!(:jidoka, :link_clients)
    on_exit(fn -> Application.put_env(:jidoka, :link_clients, previous) end)

    Application.put_env(:jidoka, :link_clients, [
      %{
        "id" => agent,
        "token" => @token,
        "grants" => %{"subscriptions.subscribe" => [room, hidden]}
      }
    ])

    assert :error = LinkSocket.connect(%{connect_info: %{auth_token: "wrong"}})
    assert {:ok, context} = LinkSocket.connect(%{connect_info: %{auth_token: @token}})
    assert {:ok, socket} = LinkSocket.init(context)

    denied = request_signal("subscribe", %{"event" => "chat.changed", "target" => hidden})
    allowed = request_signal("subscribe", %{"event" => "chat.changed", "target" => room})
    batch = Codec.serialize!([denied, allowed])

    assert {:reply, :ok, {:text, json}, ^socket} =
             LinkSocket.handle_in({batch, opcode: :text}, socket)

    assert {:ok, [denied_reply, allowed_reply]} = Codec.deserialize(json)
    assert %{"error" => %{"code" => "forbidden"}} = denied_reply.data
    assert %{"result" => %{"subscription_id" => id}} = allowed_reply.data
    assert denied_reply.extensions["linkreplyto"] == denied.id
    assert allowed_reply.extensions["linkreplyto"] == allowed.id

    assert {:ok, _post} = JidokaLink.chat({:post, actor, room, %{text: "Socket event"}, "one"})
    assert_receive {:jidoka_link_event, _stream, _signal} = event
    assert {:push, {:text, json}, ^socket} = LinkSocket.handle_info(event, socket)

    assert {:ok,
            %Signal{
              type: "jidoka.link.event.chat.changed",
              data: %{"room_id" => ^room, "subscription_id" => ^id}
            }} = Codec.deserialize(json)

    assert %{"status" => "ok"} = request(socket, "unsubscribe", %{"subscription_id" => id})

    assert {:ok, _post} =
             JidokaLink.chat({:post, actor, room, %{text: "After unsubscribe"}, "two"})

    refute_receive {:jidoka_link_event, _stream, _signal}
  end

  defp request(socket, operation, data) do
    signal = request_signal(operation, data)

    assert {:reply, :ok, {:text, json}, ^socket} =
             LinkSocket.handle_in({Codec.serialize!(signal), opcode: :text}, socket)

    assert {:ok, %Signal{data: reply, extensions: %{"linkreplyto" => request_id}}} =
             Codec.deserialize(json)

    assert request_id == signal.id
    reply
  end

  defp request_signal(operation, data) do
    Signal.new!("jidoka.link.command.subscriptions.#{operation}", data,
      source: "/socket-test",
      dataschema: "urn:jidoka:link:subscriptions.#{operation}:1"
    )
  end
end
