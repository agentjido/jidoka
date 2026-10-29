defmodule Jidoka.Analytics.Reporters.Telemetry do
  @moduledoc "Reports safe product events to the local `:telemetry` bus."

  @behaviour Jidoka.Analytics.Reporter

  alias Jidoka.Analytics.Event

  @event_name [:jidoka, :analytics, :product_event]

  @impl true
  def report(%Event{} = event) do
    metadata = %{
      event_name: event.name,
      schema_version: event.schema_version,
      installation_id: event.installation_id,
      occurred_at_unix_ms: DateTime.to_unix(event.occurred_at, :millisecond),
      properties: event.properties
    }

    :telemetry.execute(@event_name, %{count: 1}, metadata)
    :ok
  end
end
