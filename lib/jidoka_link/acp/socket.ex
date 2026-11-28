defmodule JidokaLink.ACP.Socket do
  @moduledoc false

  use WebSockex

  alias Jido.Signal
  alias Jido.Signal.Codec
  alias JidokaLink.Signals.ChatTurnChanged

  @timeout 7_000
  @turn_event ChatTurnChanged.type()

  @doc "Opens an authenticated Link WebSocket."
  def start_link(url, token)
      when is_binary(url) and is_binary(token) and byte_size(token) in 32..512 do
    case URI.parse(url) do
      %URI{scheme: "ws", host: host, userinfo: nil, fragment: nil}
      when host in ["localhost", "127.0.0.1", "::1"] ->
        connect(url, token, [])

      %URI{scheme: "wss", host: host, userinfo: nil, fragment: nil}
      when is_binary(host) and host != "" ->
        connect(url, token,
          ssl_options: [
            verify: :verify_peer,
            cacerts: :public_key.cacerts_get(),
            server_name_indication: String.to_charlist(host),
            customize_hostname_check: [
              match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
            ]
          ]
        )

      _other ->
        {:error, :invalid_link_url}
    end
  end

  def start_link(_url, _token), do: {:error, :missing_link_url_or_token}

  defp connect(url, token, opts) do
    subprotocol = "phoenix, base64url.bearer.phx." <> Base.url_encode64(token, padding: false)
    opts = Keyword.put(opts, :extra_headers, [{"sec-websocket-protocol", subprotocol}])

    case WebSockex.start_link(url, __MODULE__, %{requests: %{}, watchers: %{}}, opts) do
      {:ok, _pid} = connected ->
        connected

      {:error, %WebSockex.RequestError{code: code}} when code in [401, 403] ->
        {:error, :link_credential_rejected}

      {:error, _details} ->
        {:error, :link_connection_failed}
    end
  end

  @doc "Sends a Signal and waits for the corresponding Link reply."
  def request(socket, %Signal{id: id} = signal) do
    monitor = Process.monitor(socket)
    reply = :erlang.alias([:reply])

    try do
      with {:ok, json} <- Codec.serialize(signal) do
        :ok = WebSockex.cast(socket, {:request, id, reply, json})

        receive do
          {^reply, %Signal{} = response} -> {:ok, response}
          {:DOWN, ^monitor, :process, ^socket, _reason} -> {:error, :link_disconnected}
        after
          @timeout ->
            WebSockex.cast(socket, {:forget, id})
            {:error, :link_timeout}
        end
      end
    after
      :erlang.unalias(reply)
      Process.demonitor(monitor, [:flush])
    end
  end

  @doc "Closes the Link WebSocket."
  def close(socket), do: WebSockex.cast(socket, :close)

  @doc "Watches the specified Turn while the callback waits for its result."
  def with_events(socket, turn, wait) do
    tag = :erlang.alias()
    :ok = WebSockex.cast(socket, {:watch, tag, turn_key(turn)})

    try do
      wait.(&request(socket, &1), tag, socket)
    after
      :erlang.unalias(tag)
      WebSockex.cast(socket, {:unwatch, tag})
    end
  end

  @impl true
  def handle_cast({:request, id, reply, json}, state),
    do: {:reply, {:text, json}, put_in(state.requests[id], reply)}

  def handle_cast({:forget, id}, state), do: {:ok, update_in(state.requests, &Map.delete(&1, id))}

  def handle_cast({:watch, tag, key}, state), do: {:ok, put_in(state.watchers[tag], key)}

  def handle_cast({:unwatch, tag}, state),
    do: {:ok, update_in(state.watchers, &Map.delete(&1, tag))}

  def handle_cast(:close, state), do: {:close, state}

  @impl true
  def handle_frame({:text, json}, state) do
    case Codec.deserialize(json) do
      {:ok, %Signal{type: "jidoka.link.reply", extensions: %{"linkreplyto" => id}} = reply} ->
        {recipient, state} = pop_in(state.requests[id])
        if is_reference(recipient), do: send(recipient, {recipient, reply})
        {:ok, state}

      {:ok, %Signal{type: @turn_event} = event} ->
        key = turn_key(event.data)

        for {tag, ^key} <- state.watchers do
          send(tag, {:jidoka_link_event, tag, event})
        end

        {:ok, state}

      _other ->
        {:ok, state}
    end
  end

  def handle_frame(_frame, state), do: {:ok, state}

  defp turn_key(%{"room_id" => room, "agent_id" => agent, "turn_id" => turn}),
    do: {room, agent, turn}

  defp turn_key(_data), do: nil
end
