defmodule Jidoka.Agents.ScheduleCoordinator do
  @moduledoc """
  Polls and leases durable due schedules.

  The database owns due work and leases. This process has no authoritative
  schedule state, so a restart does not lose an occurrence. It stops polling
  while the schedule table is empty and wakes when a schedule is stored.
  """

  use GenServer

  alias Jidoka.Agents
  alias Jidoka.Agents.{ScheduleDispatcher, Schedules}

  @default_poll_interval 1_000
  @default_lease_ms 60_000
  @default_batch_size 100

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @doc "Runs one bounded durable schedule poll."
  @spec run_once(GenServer.server(), keyword()) :: {:ok, map()} | {:error, term()}
  def run_once(server \\ __MODULE__, opts \\ []) do
    GenServer.call(server, {:run_once, opts}, 60_000)
  end

  @doc "Wakes an idle coordinator after durable schedule state changes."
  @spec wake(GenServer.server()) :: :ok
  def wake(server \\ __MODULE__), do: GenServer.cast(server, :wake)

  @impl true
  def init(opts) do
    config = Application.get_env(:jidoka, __MODULE__, [])

    state = %{
      enabled: Keyword.get(opts, :enabled, Keyword.get(config, :enabled, true)),
      poll_interval:
        Keyword.get(
          opts,
          :poll_interval,
          Keyword.get(config, :poll_interval, @default_poll_interval)
        ),
      lease_ms: Keyword.get(opts, :lease_ms, Keyword.get(config, :lease_ms, @default_lease_ms)),
      batch_size:
        Keyword.get(opts, :batch_size, Keyword.get(config, :batch_size, @default_batch_size)),
      owner: Keyword.get(opts, :owner, owner()),
      poll_ref: nil,
      timer_ref: nil
    }

    state = if state.enabled, do: schedule_poll(state, 0), else: state
    {:ok, state}
  end

  @impl true
  def handle_call({:run_once, opts}, _from, state) do
    {:reply, poll(state, opts), state}
  end

  @impl true
  def handle_cast(:wake, %{enabled: true} = state), do: {:noreply, schedule_poll(state, 0)}
  def handle_cast(:wake, state), do: {:noreply, state}

  @impl true
  def handle_info({:poll, poll_ref}, %{poll_ref: poll_ref} = state) do
    state = %{state | poll_ref: nil, timer_ref: nil}
    result = poll(state, [])
    {:noreply, schedule_next_poll(state, result)}
  end

  def handle_info({:poll, _stale_ref}, state), do: {:noreply, state}

  defp poll(state, opts) do
    current_time = Keyword.get(opts, :now, DateTime.utc_now()) |> DateTime.truncate(:microsecond)

    with {:ok, due} <- Schedules.due(current_time, state.batch_size) do
      results = Enum.map(due, &dispatch_due(&1, state, current_time, opts))

      {:ok,
       %{
         due: length(due),
         delivered: Enum.count(results, &match?({:ok, :delivered}, &1)),
         stale: Enum.count(results, &match?({:ok, :stale}, &1)),
         disabled: Enum.count(results, &match?({:ok, :disabled}, &1)),
         failed: Enum.count(results, &match?({:error, _reason}, &1))
       }}
    end
  end

  defp dispatch_due(schedule, state, current_time, opts) do
    case Agents.agent_status(schedule.agent_id) do
      :ready ->
        lease_and_dispatch(schedule, state, current_time, opts)

      status when status in [:disabled, :pending, :not_found] ->
        {:ok, :disabled}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp lease_and_dispatch(schedule, state, current_time, opts) do
    lease_opts = [lease_ms: state.lease_ms, now: current_time]

    case Schedules.lease(schedule.id, state.owner, lease_opts) do
      {:ok, lease} ->
        ScheduleDispatcher.dispatch(
          lease,
          opts
          |> Keyword.take([:jido, :timeout, :on_step, :context])
          |> Keyword.put(:now, current_time)
        )

      {:error, reason} when reason in [:schedule_not_due, :schedule_busy] ->
        {:ok, :stale}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp schedule_next_poll(state, {:ok, _summary}) do
    case Schedules.any?() do
      {:ok, true} -> schedule_poll(state, state.poll_interval)
      {:ok, false} -> state
      {:error, _reason} -> schedule_poll(state, state.poll_interval)
    end
  end

  defp schedule_next_poll(state, {:error, _reason}),
    do: schedule_poll(state, state.poll_interval)

  defp schedule_poll(state, interval) do
    if state.timer_ref, do: Process.cancel_timer(state.timer_ref)

    poll_ref = make_ref()
    timer_ref = Process.send_after(self(), {:poll, poll_ref}, interval)
    %{state | poll_ref: poll_ref, timer_ref: timer_ref}
  end

  defp owner, do: "#{node()}:#{inspect(self())}:#{System.unique_integer([:positive])}"
end
