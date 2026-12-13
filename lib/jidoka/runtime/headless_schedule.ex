defmodule Jidoka.Runtime.HeadlessSchedule do
  @moduledoc false
  use GenServer

  alias Jidoka.Runtime

  @poll 2_000

  def child_spec(opts) do
    %{
      id: {__MODULE__, Keyword.fetch!(opts, :id)},
      start: {GenServer, :start_link, [__MODULE__, opts]}
    }
  end

  @impl true
  def init(opts) do
    interval = Keyword.fetch!(opts, :interval)
    true = is_integer(interval) and interval >= @poll
    true = Keyword.get(opts, :identity, :slot) in [:slot, :legacy]
    send(self(), :poll)

    {:ok, %{opts: opts, interval: interval, done_slot: nil, task: nil}}
  end

  @impl true
  def handle_info(:poll, state) do
    Process.send_after(self(), :poll, @poll)
    slot = div(System.system_time(:millisecond), state.interval)
    {:noreply, dispatch(state, slot)}
  end

  def handle_info({ref, result}, %{task: {ref, slot}} = state) do
    Process.demonitor(ref, [:flush])
    done = if result in [:ok, :skip, :terminal_failure], do: slot, else: state.done_slot
    {:noreply, %{state | task: nil, done_slot: done}}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{task: {ref, _slot}} = state) do
    {:noreply, %{state | task: nil}}
  end

  defp dispatch(%{task: {_ref, _slot}} = state, _now), do: state
  defp dispatch(%{done_slot: slot} = state, slot), do: state

  defp dispatch(state, slot) do
    opts = state.opts

    task =
      Task.Supervisor.async_nolink(Jidoka.Runtime.HeadlessTasks, fn ->
        {module, function} = Keyword.fetch!(opts, :signal)
        id = "schedule/#{Keyword.fetch!(opts, :id)}/#{slot * state.interval}"

        legacy = Keyword.get(opts, :identity, :slot) == :legacy

        with {:ok, %Jido.Signal{} = signal} <- apply(module, function, [id]),
             :ok <- validate_slot(signal.id, id, legacy),
             {:ok, _outcome} <-
               Runtime.run_headless(Keyword.fetch!(opts, :agent), signal,
                 host_run: if(legacy, do: nil, else: :signal),
                 context: Keyword.get(opts, :context),
                 result: Keyword.fetch!(opts, :result)
               ) do
          :ok
        end
      end)

    %{state | task: {task.ref, slot}}
  end

  defp validate_slot(id, id, _), do: :ok
  defp validate_slot(_, _, true), do: :ok
  defp validate_slot(_, _, false), do: {:error, :schedule_id_mismatch}
end
