defmodule JidokaAdmin.DiagnosticReport do
  @moduledoc false

  alias Jidoka.{Agents, Chat, Runtime, Storage, System}
  alias JidokaAdmin.Traces

  @event_limit 100

  @doc "Builds the diagnostic report with an optional Chat Turn trace."
  def build(turn_id) do
    current = Runtime.configuration_status()
    upgrades = System.upgrade_status()

    %{
      schema_version: 1,
      generated_at: DateTime.to_iso8601(DateTime.utc_now()),
      version: upgrades.installed,
      otp_release: List.to_string(:erlang.system_info(:otp_release)),
      storage_target: Storage.target(),
      runtime: Map.take(current, [:enabled?, :runtime_running?, :reply_worker_running?]),
      definitions: summary(Agents.definition_counts()),
      reply_queue: summary(Chat.reply_work_counts()),
      trace: trace(turn_id)
    }
  end

  defp trace(nil), do: nil

  defp trace(id) do
    case Traces.turn(id) do
      {:ok, %{work: work, events: events}} ->
        %{
          state: work.state,
          events_truncated: length(events) > @event_limit,
          events: events |> Enum.take(@event_limit) |> Enum.map(&event/1)
        }

      {:error, _reason} ->
        %{state: :unavailable}
    end
  end

  defp event(event) do
    event
    |> Map.take([:at, :stage, :status, :duration_ms, :source])
    |> Map.put(
      :details,
      Map.take(event.details, [
        :call,
        :attempt,
        :round,
        :effects,
        :input_tokens,
        :output_tokens,
        :total_tokens
      ])
    )
  end

  defp summary({:ok, fields}), do: Map.new(fields)
  defp summary({:error, _reason}), do: nil
end
