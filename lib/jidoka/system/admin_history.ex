defmodule Jidoka.System.AdminHistory do
  @moduledoc false
  use GenServer

  @capacity 1_000
  @turn_event [:jidoka, :runtime, :turn]
  @queue_stages [:prepared, :retry_scheduled, :reply_published, :failed, :cancelled, :completed]

  def start_link(services), do: GenServer.start_link(__MODULE__, services, name: __MODULE__)

  def events(filter) do
    GenServer.call(__MODULE__, {:events, filter})
  catch
    :exit, _reason -> []
  end

  @impl true
  def init(services) do
    :telemetry.detach(__MODULE__)
    :ok = :telemetry.attach(__MODULE__, @turn_event, &__MODULE__.observe/4, self())
    send(self(), :check_services)
    {:ok, %{history: :queue.new(), services: services, monitors: %{}, seen: MapSet.new()}}
  end

  @impl true
  def terminate(_reason, _state), do: :telemetry.detach(__MODULE__)

  def observe(@turn_event, %{system_time: at}, %{turn_id: id, stage: stage} = data, pid)
      when stage in @queue_stages do
    fields = [:reason, :retry_at, :status, :activation_id, :durability, :definition_version]

    event =
      data
      |> Map.take(fields)
      |> Map.merge(%{at: at, turn_id: id, stage: stage, service: "Chat reply queue"})

    send(pid, {:observed, event})
    :ok
  end

  def observe(_event, _measurements, _metadata, _pid), do: :ok

  @impl true
  def handle_call({:events, :services}, _from, state) do
    {:reply, :queue.to_list(state.history), state}
  end

  @impl true
  def handle_info({:observed, event}, state), do: {:noreply, remember(state, event)}

  def handle_info(:check_services, state) do
    Process.send_after(self(), :check_services, 1_000)
    {:noreply, Enum.reduce(state.services, state, &monitor_service/2)}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Map.pop(state.monitors, ref) do
      {nil, _monitors} ->
        {:noreply, state}

      {{name, label}, monitors} ->
        state = remember(%{state | monitors: monitors}, service_event(label, :stopped))
        {:noreply, monitor_service({label, name}, state)}
    end
  end

  defp monitor_service({label, name}, state) do
    pid = Process.whereis(name)

    if is_pid(pid) and
         not Enum.any?(state.monitors, fn {_ref, {seen, _label}} -> seen == name end) do
      monitors = Map.put(state.monitors, Process.monitor(pid), {name, label})
      stage = if MapSet.member?(state.seen, name), do: :restarted, else: :started

      remember(
        %{state | monitors: monitors, seen: MapSet.put(state.seen, name)},
        service_event(label, stage)
      )
    else
      state
    end
  end

  defp service_event(label, stage) do
    %{at: System.system_time(:millisecond), service: label, stage: stage}
  end

  defp remember(state, event) do
    history = :queue.in(event, state.history)
    history = if :queue.len(history) > @capacity, do: :queue.drop(history), else: history
    %{state | history: history}
  end
end
