defmodule Jidoka.Agents.ScheduleCoordinator do
  @moduledoc """
  Polls and leases durable due schedules.

  The database owns due work and leases. This process has no authoritative
  schedule state, so a restart does not lose an occurrence. It stops polling
  while the schedule table is empty and wakes when a schedule is stored.
  """

  use GenServer

  require Logger

  alias Jidoka.Agents
  alias Jidoka.Agents.{ScheduleDispatcher, Schedules}

  @default_poll_interval 1_000
  @default_lease_ms 60_000
  @default_batch_size 100
  @default_dispatch_timeout 60_000
  @batch_completion_margin 5_000
  @startup_options [:name, :enabled, :poll_interval, :lease_ms, :batch_size, :owner]
  @config_options [:enabled, :poll_interval, :lease_ms, :batch_size, :owner]
  @poll_options [:now, :jido, :timeout, :on_step, :context]
  @task_supervisor Jidoka.Agents.ScheduleTaskSupervisor
  @invalid_config :invalid_schedule_coordinator_config
  @invalid_poll_options :invalid_schedule_poll_options

  @doc """
  Starts the durable schedule coordinator.

  Allowed options are `:name`, `:enabled`, `:poll_interval`, `:lease_ms`,
  `:batch_size`, and `:owner`. Unknown options return
  `{:error, :invalid_schedule_coordinator_config}`.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ [])

  def start_link(opts) when is_list(opts) do
    if Keyword.keyword?(opts) do
      config = Application.get_env(:jidoka, __MODULE__, [])

      with {:ok, _state} <- coordinator_state(opts, config) do
        name = Keyword.get(opts, :name, __MODULE__)
        GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
      end
    else
      {:error, @invalid_config}
    end
  end

  def start_link(_opts), do: {:error, @invalid_config}

  @doc """
  Runs one bounded durable schedule poll.

  Allowed options are `:now`, `:jido`, `:timeout`, `:on_step`, and `:context`.
  `:timeout` is the positive dispatch timeout for each concurrent worker. The
  caller waits for that timeout plus a small coordinator completion margin.
  """
  @spec run_once(GenServer.server(), keyword()) :: {:ok, map()} | {:error, term()}
  def run_once(server \\ __MODULE__, opts \\ [])

  def run_once(server, opts) do
    with :ok <- validate_poll_options(opts) do
      GenServer.call(server, {:run_once, opts}, call_timeout(opts))
    end
  end

  @doc "Wakes an idle coordinator after durable schedule state changes."
  @spec wake(GenServer.server()) :: :ok
  def wake(server \\ __MODULE__), do: GenServer.cast(server, :wake)

  @impl true
  def init(opts) do
    config = Application.get_env(:jidoka, __MODULE__, [])

    with {:ok, state} <- coordinator_state(opts, config) do
      state = if state.enabled, do: schedule_poll(state, 0), else: state
      {:ok, state}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def handle_call({:run_once, opts}, from, state) do
    case begin_poll(state, opts, from, false) do
      {:reply, result, state} -> {:reply, result, state}
      {:noreply, state} -> {:noreply, state}
    end
  end

  @impl true
  def handle_cast(:wake, %{enabled: true} = state) do
    if batch_active?(state) do
      {:noreply, %{state | poll_pending: true}}
    else
      {:noreply, schedule_poll(state, 0)}
    end
  end

  def handle_cast(:wake, state), do: {:noreply, state}

  @impl true
  def handle_info({:poll, poll_ref}, %{poll_ref: poll_ref} = state) do
    state = %{state | poll_ref: nil, timer_ref: nil}

    case begin_poll(state, [], nil, true) do
      {:reply, result, state} -> {:noreply, after_batch(state, true, result)}
      {:noreply, state} -> {:noreply, state}
    end
  end

  def handle_info({:poll, _stale_ref}, state), do: {:noreply, state}

  def handle_info({reference, result}, state) when is_reference(reference) do
    case Map.pop(state.in_flight, reference) do
      {nil, _in_flight} ->
        {:noreply, state}

      {%{batch_ref: batch_ref}, in_flight} ->
        Process.demonitor(reference, [:flush])
        state = %{state | in_flight: in_flight}
        {:noreply, record_task_result(state, batch_ref, result)}
    end
  end

  def handle_info({:DOWN, reference, :process, _pid, reason}, state) do
    case Map.pop(state.in_flight, reference) do
      {nil, _in_flight} ->
        {:noreply, state}

      {%{batch_ref: batch_ref, lease: lease}, in_flight} ->
        _ = Schedules.fail(lease, {:schedule_worker_exit, reason})
        state = %{state | in_flight: in_flight}

        {:noreply,
         record_task_result(state, batch_ref, {:error, {:schedule_worker_exit, reason}})}
    end
  end

  defp begin_poll(state, opts, from, automatic?) do
    if batch_active?(state) do
      defer_poll(state, automatic?)
    else
      start_poll(state, opts, from, automatic?)
    end
  end

  defp start_poll(state, opts, from, automatic?) do
    current_time = Keyword.get(opts, :now, DateTime.utc_now()) |> DateTime.truncate(:microsecond)

    case Schedules.due(current_time, state.batch_size) do
      {:ok, due} ->
        batch_ref = make_ref()

        batch = %{
          from: from,
          automatic?: automatic?,
          pending: 0,
          summary: %{due: length(due), delivered: 0, stale: 0, disabled: 0, failed: 0}
        }

        state = put_in(state.batches[batch_ref], batch)
        state = Enum.reduce(due, state, &start_due(&1, &2, batch_ref, current_time, opts))

        case state.batches[batch_ref].pending do
          0 -> complete_batch(state, batch_ref, :return)
          _pending -> {:noreply, state}
        end

      {:error, _reason} = error ->
        {:reply, error, state}
    end
  end

  defp start_due(schedule, state, batch_ref, current_time, opts) do
    case Agents.agent_status(schedule.agent_id) do
      :ready ->
        lease_and_start(schedule, state, batch_ref, current_time, opts)

      status when status in [:disabled, :pending, :not_found] ->
        record_immediate(state, batch_ref, {:ok, :disabled})

      {:error, reason} ->
        record_immediate(state, batch_ref, {:error, reason})
    end
  end

  defp lease_and_start(schedule, state, batch_ref, current_time, opts) do
    lease_opts = [lease_ms: state.lease_ms, now: current_time]

    case Schedules.lease(schedule.id, state.owner, lease_opts) do
      {:ok, lease} ->
        dispatch_opts =
          opts
          |> Keyword.take([:jido, :timeout, :on_step, :context])
          |> Keyword.put(:now, current_time)

        task =
          Task.Supervisor.async_nolink(@task_supervisor, fn ->
            ScheduleDispatcher.dispatch(lease, dispatch_opts)
          end)

        state
        |> put_in([:in_flight, task.ref], %{
          batch_ref: batch_ref,
          lease: lease,
          pid: task.pid
        })
        |> update_in([:batches, batch_ref, :pending], &(&1 + 1))

      {:error, reason} when reason in [:schedule_not_due, :schedule_busy] ->
        record_immediate(state, batch_ref, {:ok, :stale})

      {:error, reason} ->
        record_immediate(state, batch_ref, {:error, reason})
    end
  end

  defp record_immediate(state, batch_ref, result) do
    update_in(state.batches[batch_ref].summary, &add_result(&1, result))
  end

  defp record_task_result(state, batch_ref, result) do
    state =
      state
      |> update_in([:batches, batch_ref, :pending], &(&1 - 1))
      |> update_in([:batches, batch_ref, :summary], &add_result(&1, result))

    emit_result(result)

    case state.batches[batch_ref].pending do
      0 ->
        {:reply, _result, state} = complete_batch(state, batch_ref, :send)
        state

      _pending ->
        state
    end
  end

  defp add_result(summary, {:ok, result}) when result in [:delivered, :stale, :disabled],
    do: Map.update!(summary, result, &(&1 + 1))

  defp add_result(summary, {:error, _reason}), do: Map.update!(summary, :failed, &(&1 + 1))

  defp complete_batch(state, batch_ref, mode) do
    {batch, batches} = Map.pop!(state.batches, batch_ref)
    result = {:ok, batch.summary}
    if mode == :send and batch.from, do: GenServer.reply(batch.from, result)

    state = %{state | batches: batches}
    state = if mode == :send, do: after_batch(state, batch.automatic?, result), else: state
    {:reply, result, state}
  end

  defp defer_poll(state, true), do: {:noreply, %{state | poll_pending: true}}
  defp defer_poll(state, false), do: {:reply, {:error, :schedule_poll_in_progress}, state}

  defp after_batch(%{poll_pending: true} = state, _automatic?, _result) do
    state
    |> Map.put(:poll_pending, false)
    |> schedule_poll(0)
  end

  defp after_batch(state, true, result), do: schedule_next_poll(state, result)
  defp after_batch(state, false, _result), do: state

  defp emit_result(result) do
    :telemetry.execute(
      [:jidoka, :agents, :schedule, :dispatch],
      %{count: 1},
      %{result: result_category(result)}
    )

    case result do
      {:error, reason} -> Logger.warning("Agent schedule delivery failed: #{inspect(reason)}")
      _result -> :ok
    end
  end

  defp result_category({:ok, result}), do: result
  defp result_category({:error, _reason}), do: :failed

  defp schedule_next_poll(state, {:ok, _summary}) do
    case Schedules.pollable?() do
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

  defp coordinator_state(opts, config) do
    if valid_options?(opts, @startup_options) and valid_options?(config, @config_options) do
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
        timer_ref: nil,
        poll_pending: false,
        in_flight: %{},
        batches: %{}
      }

      if valid_state?(state), do: {:ok, state}, else: {:error, @invalid_config}
    else
      {:error, @invalid_config}
    end
  end

  defp valid_state?(state) do
    is_boolean(state.enabled) and positive_integer?(state.poll_interval) and
      positive_integer?(state.lease_ms) and positive_integer?(state.batch_size) and
      is_binary(state.owner) and state.owner != ""
  end

  defp validate_poll_options(opts) when is_list(opts) do
    valid? =
      valid_options?(opts, @poll_options) and valid_now?(Keyword.get(opts, :now)) and
        valid_timeout?(Keyword.get(opts, :timeout)) and
        valid_callback?(Keyword.get(opts, :on_step)) and
        valid_context?(Keyword.get(opts, :context)) and valid_jido?(Keyword.get(opts, :jido))

    if valid?, do: :ok, else: {:error, @invalid_poll_options}
  end

  defp validate_poll_options(_opts), do: {:error, @invalid_poll_options}

  defp valid_now?(nil), do: true
  defp valid_now?(%DateTime{}), do: true
  defp valid_now?(_value), do: false

  defp valid_timeout?(nil), do: true
  defp valid_timeout?(value), do: positive_integer?(value)

  defp valid_callback?(nil), do: true
  defp valid_callback?(value), do: is_function(value, 2)

  defp valid_context?(nil), do: true
  defp valid_context?(value), do: is_map(value) and not is_struct(value)

  defp valid_jido?(nil), do: true
  defp valid_jido?(value), do: is_atom(value)

  defp positive_integer?(value), do: is_integer(value) and value > 0

  defp valid_options?(opts, allowed),
    do: Keyword.keyword?(opts) and Keyword.keys(opts) -- allowed == []

  defp call_timeout(opts) do
    Keyword.get(opts, :timeout, @default_dispatch_timeout) + @batch_completion_margin
  end

  defp batch_active?(state), do: map_size(state.batches) > 0

  defp owner, do: "#{node()}:#{inspect(self())}:#{System.unique_integer([:positive])}"
end
