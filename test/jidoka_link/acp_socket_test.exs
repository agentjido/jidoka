defmodule JidokaLinkTest.ACPSocketTest do
  use ExUnit.Case, async: false

  import Mimic, only: [verify_on_exit!: 1]

  alias Jido.Signal
  alias Jido.Signal.Codec
  alias JidokaLink.ACP.Socket
  alias JidokaTest.Integration.LinkClient

  @moduletag :unit
  @token String.duplicate("a", 32)
  @turn %{"room_id" => "room_fixture", "agent_id" => "research", "turn_id" => "reply_fixture"}

  setup :verify_on_exit!

  setup do
    Mimic.copy(WebSockex)
    Mimic.copy(:public_key)
    :ok
  end

  test "requires a token and accepts plaintext only over loopback without user information or fragments" do
    Mimic.reject(WebSockex, :start_link, 4)

    for url <- [
          "ws://remote.example.test/socket",
          "http://localhost/socket",
          "wss:///socket",
          "wss://user@example.test/socket",
          "wss://example.test/socket#fragment"
        ] do
      assert {:error, :invalid_link_url} = Socket.start_link(url, @token)
    end

    assert {:error, :missing_link_url_or_token} = Socket.start_link(nil, @token)

    assert {:error, :missing_link_url_or_token} =
             Socket.start_link("ws://localhost/socket", "short")
  end

  test "adds the bearer subprotocol and verifies the hostname for TLS connections" do
    caller = self()
    Mimic.expect(:public_key, :cacerts_get, fn -> [] end)
    subprotocol = "phoenix, base64url.bearer.phx." <> Base.url_encode64(@token, padding: false)

    Mimic.expect(WebSockex, :start_link, fn "wss://jidoka.example.test/socket",
                                            Socket,
                                            _state,
                                            opts ->
      assert opts[:extra_headers] == [{"sec-websocket-protocol", subprotocol}]
      assert opts[:ssl_options][:verify] == :verify_peer
      assert opts[:ssl_options][:cacerts] == []
      assert opts[:ssl_options][:server_name_indication] == ~c"jidoka.example.test"
      assert is_function(opts[:ssl_options][:customize_hostname_check][:match_fun], 2)
      {:ok, caller}
    end)

    assert {:ok, ^caller} = Socket.start_link("wss://jidoka.example.test/socket", @token)

    for {reason, expected} <- [
          {%WebSockex.RequestError{code: 401}, :link_credential_rejected},
          {%WebSockex.RequestError{code: 403}, :link_credential_rejected},
          {:econnrefused, :link_connection_failed}
        ] do
      Mimic.expect(WebSockex, :start_link, fn "ws://localhost/socket", Socket, _state, opts ->
        assert opts == [extra_headers: [{"sec-websocket-protocol", subprotocol}]]
        {:error, reason}
      end)

      assert {:error, ^expected} = Socket.start_link("ws://localhost/socket", @token)
    end
  end

  test "returns only the reply that matches the sent request and removes it after delivery" do
    transport = self()
    request = LinkClient.signal("query", "catalog.search", %{})
    expected = reply(request.id)

    Mimic.expect(WebSockex, :cast, fn ^transport, {:request, id, _recipient, json} = cast ->
      assert id == request.id
      assert {:ok, ^request} = Codec.deserialize(json)
      assert {:reply, {:text, ^json}, state} = Socket.handle_cast(cast, socket_state())
      assert {:ok, ^state} = Socket.handle_frame(frame(reply("other")), state)
      assert {:ok, ^state} = Socket.handle_frame({:text, "malformed"}, state)
      assert {:ok, ^state} = Socket.handle_frame({:binary, "unrelated"}, state)
      assert {:ok, state} = Socket.handle_frame(frame(expected), state)
      assert {:ok, ^state} = Socket.handle_frame(frame(expected), state)
      :ok
    end)

    assert {:ok, ^expected} = Socket.request(transport, request)
    refute_received {_recipient, ^expected}
  end

  test "filters events by Turn and removes the watch even if the waiter exits early" do
    transport = self()

    Mimic.expect(WebSockex, :cast, fn ^transport, {:watch, tag, _turn} = cast ->
      assert {:ok, state} = Socket.handle_cast(cast, socket_state())

      assert {:ok, ^state} =
               Socket.handle_frame(frame(changed(%{@turn | "turn_id" => "reply_other"})), state)

      assert {:ok, ^state} = Socket.handle_frame(frame(changed(%{})), state)
      assert {:ok, ^state} = Socket.handle_frame(frame(changed(@turn)), state)
      send(self(), {:watch_state, tag, state})
      :ok
    end)

    Mimic.expect(WebSockex, :cast, fn ^transport, {:unwatch, tag} = cast ->
      assert_received {:watch_state, ^tag, state}
      assert {:ok, state} = Socket.handle_cast(cast, state)
      assert {:ok, ^state} = Socket.handle_frame(frame(changed(@turn)), state)
      :ok
    end)

    assert catch_throw(
             Socket.with_events(transport, @turn, fn _request, tag, ^transport ->
               assert_received {:jidoka_link_event, ^tag, %Signal{data: @turn}}
               refute_received {:jidoka_link_event, ^tag, _}
               throw(:finished_waiting)
             end)
           ) == :finished_waiting

    refute_received {:jidoka_link_event, _, _}
  end

  test "reports a disconnected peer while awaiting a reply and can close a live socket" do
    peer = start_supervised!({Agent, fn -> nil end}, restart: :temporary)
    request = LinkClient.signal("query", "catalog.search", %{})

    Mimic.expect(WebSockex, :cast, fn ^peer, {:request, _id, _recipient, _json} ->
      Agent.stop(peer)
      :ok
    end)

    assert {:error, :link_disconnected} = Socket.request(peer, request)

    observer = self()

    Mimic.expect(WebSockex, :cast, fn ^observer, :close ->
      assert {:close, %{}} = Socket.handle_cast(:close, socket_state())
      :ok
    end)

    assert :ok = Socket.close(observer)
  end

  defp changed(data),
    do: Signal.new!("jidoka.link.event.chat.turn.changed", data, source: "/link-test")

  defp frame(signal), do: {:text, Codec.serialize!(signal)}

  defp reply(request_id),
    do:
      Signal.new!("jidoka.link.reply", %{"status" => "ok"},
        source: "/link-test",
        extensions: %{"linkreplyto" => request_id}
      )

  defp socket_state, do: %{requests: %{}, watchers: %{}}
end
