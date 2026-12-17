defmodule JidokaTest.Integration.LinkClient do
  @moduledoc "Sends Link Signal batches and reads JSON replies and events."

  use Boundary,
    top_level?: true,
    deps: [JidokaLink, JidokaTest.LinkWebSocketFixture],
    check: [aliases: true]

  import ExUnit.Assertions, only: [assert: 1]

  alias Jido.Signal
  alias Jido.Signal.Codec
  alias JidokaTest.Integration.LinkClient.WebSocket
  alias JidokaTest.LinkWebSocketFixture

  def signal(kind, operation, data, version \\ 1) do
    Signal.new!("jidoka.link.#{kind}.#{operation}", data,
      source: "/jidoka/test/integration",
      dataschema: "urn:jidoka:link:#{operation}:#{version}"
    )
  end

  def connection_options(:in_process, contexts) when is_list(contexts),
    do: Enum.map(contexts, &{:in_process, &1})

  def connection_options(:in_process, context), do: {:in_process, context}
  def connection_options(:websocket, context), do: LinkWebSocketFixture.start!(context)

  def connect({:in_process, context}), do: JidokaLink.open_events(context)

  def connect({:websocket, url, token}) do
    id = make_ref()
    socket = ExUnit.Callbacks.start_supervised!({WebSocket, {url, token, self()}}, id: id)
    {:ok, {:websocket, socket, id}}
  end

  def close({:websocket, _socket, id}), do: ExUnit.Callbacks.stop_supervised(id)
  def close(context), do: JidokaLink.close_events(context)

  def batch(connection, signals) when is_list(signals) do
    with {:ok, frame} <- Codec.serialize(signals) do
      exchange(connection, frame)
    end
  end

  def request!(connection, kind, operation, data) do
    signal = signal(kind, operation, data)
    id = signal.id
    assert {:ok, [%{"linkreplyto" => ^id, "data" => reply}]} = batch(connection, [signal])
    reply
  end

  defp exchange({:websocket, socket, _id}, frame), do: WebSocket.batch(socket, frame)

  defp exchange(context, frame) do
    with {:ok, reply} <- JidokaLink.handle_json(context, frame), do: JSON.decode(reply)
  end

  def receive_event(connection, timeout \\ 5_000)

  def receive_event({:websocket, socket, _id}, timeout),
    do: WebSocket.receive_event(socket, timeout)

  def receive_event(%{event_stream: stream} = context, timeout) do
    receive do
      {:jidoka_link_event, ^stream, _signal} = message ->
        with {:ok, json} <- JidokaLink.event_json(context, message), do: JSON.decode(json)
    after
      timeout -> {:error, :event_timeout}
    end
  end
end
