defmodule JidokaTest.Integration.LinkClient.WebSocket do
  @moduledoc false

  use WebSockex, restart: :temporary

  @timeout 5_000

  def start_link({url, token, owner}) do
    protocol = "phoenix, base64url.bearer.phx." <> Base.url_encode64(token, padding: false)
    headers = [{"sec-websocket-protocol", protocol}]

    WebSockex.start_link(url, __MODULE__, owner, extra_headers: headers)
  end

  def batch(socket, frame) do
    with :ok <- WebSockex.send_frame(socket, {:text, frame}, @timeout) do
      receive_frame(socket, :link_batch_reply, @timeout)
    end
  end

  def receive_event(socket, timeout) do
    case receive_frame(socket, :link_event, timeout) do
      {:error, :link_timeout} -> {:error, :event_timeout}
      result -> result
    end
  end

  @impl true
  def handle_frame({:text, json}, owner) do
    reply = JSON.decode(json)
    tag = if match?({:ok, %{}}, reply), do: :link_event, else: :link_batch_reply
    send(owner, {tag, self(), reply})
    {:ok, owner}
  end

  defp receive_frame(socket, tag, timeout) do
    monitor = Process.monitor(socket)

    try do
      receive do
        {^tag, ^socket, result} -> result
        {:DOWN, ^monitor, :process, ^socket, reason} -> {:error, {:link_disconnected, reason}}
      after
        timeout -> {:error, :link_timeout}
      end
    after
      Process.demonitor(monitor, [:flush])
    end
  end
end
