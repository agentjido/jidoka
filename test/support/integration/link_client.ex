defmodule JidokaTest.Integration.LinkClient do
  @moduledoc "Sends Link Signal batches and reads JSON replies and events."

  use Boundary, top_level?: true, deps: [JidokaLink], check: [aliases: true]

  alias Jido.Signal
  alias Jido.Signal.Codec

  def signal(kind, operation, data, version \\ 1) do
    Signal.new!("jidoka.link.#{kind}.#{operation}", data,
      source: "/jidoka/test/integration",
      dataschema: "urn:jidoka:link:#{operation}:#{version}"
    )
  end

  def batch(context, signals) when is_list(signals) do
    with {:ok, frame} <- Codec.serialize(signals),
         {:ok, reply} <- JidokaLink.handle_json(context, frame) do
      JSON.decode(reply)
    end
  end

  defdelegate open_events(context), to: JidokaLink
  defdelegate close_events(context), to: JidokaLink

  def receive_event(%{event_stream: stream} = context, timeout \\ 5_000) do
    receive do
      {:jidoka_link_event, ^stream, _signal} = message ->
        with {:ok, json} <- JidokaLink.event_json(context, message), do: JSON.decode(json)
    after
      timeout -> {:error, :event_timeout}
    end
  end
end
