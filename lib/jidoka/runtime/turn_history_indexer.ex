defmodule Jidoka.Runtime.TurnHistoryIndexer do
  @moduledoc false

  use GenServer

  alias Jidoka.{Chat, Storage}
  alias Jidoka.Runtime.SessionStore

  @idle_ms 2_000
  @retry_ms 30_000
  @batch_size 12

  def start_link(options), do: GenServer.start_link(__MODULE__, options, name: __MODULE__)

  @impl true
  def init(_options) do
    schedule(@idle_ms)
    {:ok, nil}
  end

  @impl true
  def handle_info(:index, state) do
    interval =
      case run_batch() do
        {:ok, @batch_size} -> 25
        _result -> @idle_ms
      end

    schedule(interval)
    {:noreply, state}
  end

  def run_batch do
    now = System.system_time(:millisecond)

    with :ok <- prepare(),
         {:ok, turns} <- Chat.turn_history_work({:pending, now, @batch_size}) do
      Enum.each(turns, &index(&1, now))
      {:ok, length(turns)}
    end
  end

  defp prepare do
    case Storage.turn_history_rebuild_required?() do
      {:ok, true} ->
        with :ok <- Chat.turn_history_work(:requeue),
             do: Storage.finish_turn_history_rebuild()

      {:ok, false} ->
        :ok

      {:error, _reason} = error ->
        error
    end
  end

  defp index(turn, now) do
    next =
      with {:ok, text} <- Chat.turn_history_work({:trigger_text, turn}),
           {:ok, entries} <- SessionStore.history_entries(turn, text),
           :ok <- Storage.save_turn_history(turn, entries) do
        nil
      else
        {:error, _reason} -> now + @retry_ms
      end

    Chat.turn_history_work({:update, turn, next})
  end

  defp schedule(interval), do: Process.send_after(self(), :index, interval)
end
