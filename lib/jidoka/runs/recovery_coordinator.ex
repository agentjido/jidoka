defmodule Jidoka.Runs.RecoveryCoordinator do
  @moduledoc """
  Reconciles incomplete product runs with saved Jido Durable executions.

  The process keeps only one bounded recovery batch in memory.
  """

  use GenServer

  require Logger

  alias Jidoka.Runs
  alias Jidoka.Runs.Store

  @task_supervisor Jidoka.Runs.RecoveryTaskSupervisor
  @default_poll_interval 1_000
  @default_batch_size 25
  @default_timeout 60_000
  @completion_margin 5_000
  @allowed_options [:name, :enabled, :poll_interval, :batch_size, :timeout]
  @run_options [:jido, :now, :operation_timeout]

  @doc "Starts the durable background run recovery coordinator."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) when is_list(opts) do
    config = Application.get_env(:jidoka, __MODULE__, [])

    with {:ok, state} <- state(opts, config) do
      name = Keyword.get(opts, :name, __MODULE__)
      GenServer.start_link(__MODULE__, state, if(name, do: [name: name], else: []))
    end
  end

  @doc "Runs one bounded recovery batch."
  @spec run_once(GenServer.server(), keyword()) :: {:ok, map()} | {:error, term()}
  def run_once(server \\ __MODULE__, opts \\ []) do
    if valid_run_options?(opts) do
      timeout = Keyword.get(opts, :operation_timeout, @default_timeout)
      call_timeout = if(timeout == :infinity, do: :infinity, else: timeout + @completion_margin)
      GenServer.call(server, {:run_once, opts}, call_timeout)
    else
      {:error, :invalid_background_run_recovery_options}
    end
  end

  @doc "Wakes recovery after one product run is saved."
  @spec wake(GenServer.server()) :: :ok
  def wake(server \\ __MODULE__), do: GenServer.cast(server, :wake)

  @impl true
  def init(state) do
    state = if state.enabled, do: schedule(state, 0), else: state
    {:ok, state}
  end

  @impl true
  def handle_call({:run_once, opts}, from, %{task: nil} = state) do
    {:noreply, start_batch(state, opts, from, false)}
  end

  def handle_call({:run_once, _opts}, _from, state),
    do: {:reply, {:error, :background_run_recovery_in_progress}, state}

  @impl true
  def handle_cast(:wake, %{enabled: true, task: nil} = state),
    do: {:noreply, schedule(state, 0)}

  def handle_cast(:wake, %{enabled: true} = state),
    do: {:noreply, %{state | poll_pending: true}}

  def handle_cast(:wake, state), do: {:noreply, state}

  @impl true
  def handle_info({:poll, poll_ref}, %{poll_ref: poll_ref, task: nil} = state) do
    state = %{state | poll_ref: nil, timer_ref: nil}
    {:noreply, start_batch(state, [], nil, true)}
  end

  def handle_info({:poll, _poll_ref}, state), do: {:noreply, state}

  def handle_info({reference, result}, %{task: %{ref: reference}} = state) do
    Process.demonitor(reference, [:flush])
    {:noreply, finish_batch(state, result)}
  end

  def handle_info({:DOWN, reference, :process, _pid, reason}, %{task: %{ref: reference}} = state) do
    result = {:error, {:background_run_recovery_worker_exit, reason}}
    {:noreply, finish_batch(state, result)}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp start_batch(state, opts, from, automatic?) do
    task =
      Task.Supervisor.async_nolink(@task_supervisor, fn ->
        recover_batch(state.batch_size, Keyword.put_new(opts, :operation_timeout, state.timeout))
      end)

    %{state | task: %{ref: task.ref, pid: task.pid, from: from, automatic?: automatic?}}
  end

  defp recover_batch(limit, opts) do
    with {:ok, runs} <- Store.incomplete(limit) do
      summary = %{pending: length(runs), completed: 0, failed: 0, waiting: 0, deferred: 0}

      result =
        Enum.reduce(runs, summary, fn run, current ->
          case Runs.recover(run.id, opts) do
            {:ok, %{state: :completed}} ->
              Map.update!(current, :completed, &(&1 + 1))

            {:ok, %{state: state}} when state in [:failed, :uncertain] ->
              Map.update!(current, :failed, &(&1 + 1))

            {:ok, _run} ->
              Map.update!(current, :waiting, &(&1 + 1))

            {:error, _reason} ->
              Map.update!(current, :deferred, &(&1 + 1))
          end
        end)

      {:ok, result}
    end
  end

  defp finish_batch(state, result) do
    if state.task.from, do: GenServer.reply(state.task.from, result)
    emit_result(result)

    automatic? = state.task.automatic?
    state = %{state | task: nil}

    cond do
      state.poll_pending -> state |> Map.put(:poll_pending, false) |> schedule(0)
      automatic? -> schedule(state, state.poll_interval)
      true -> state
    end
  end

  defp schedule(state, interval) do
    if state.timer_ref, do: Process.cancel_timer(state.timer_ref)
    poll_ref = make_ref()
    timer_ref = Process.send_after(self(), {:poll, poll_ref}, interval)
    %{state | poll_ref: poll_ref, timer_ref: timer_ref}
  end

  defp emit_result(result) do
    :telemetry.execute([:jidoka, :runs, :recovery], %{count: 1}, %{
      result: if(match?({:ok, _summary}, result), do: :completed, else: :failed)
    })

    if match?({:error, _reason}, result),
      do: Logger.warning("Background run recovery failed: #{inspect(result)}")
  end

  defp state(opts, config) do
    if valid_options?(opts, @allowed_options) and
         valid_options?(config, @allowed_options -- [:name]) do
      state = %{
        enabled: Keyword.get(opts, :enabled, Keyword.get(config, :enabled, true)),
        poll_interval:
          Keyword.get(
            opts,
            :poll_interval,
            Keyword.get(config, :poll_interval, @default_poll_interval)
          ),
        batch_size:
          Keyword.get(opts, :batch_size, Keyword.get(config, :batch_size, @default_batch_size)),
        timeout: Keyword.get(opts, :timeout, Keyword.get(config, :timeout, @default_timeout)),
        poll_ref: nil,
        timer_ref: nil,
        poll_pending: false,
        task: nil
      }

      if is_boolean(state.enabled) and positive?(state.poll_interval) and
           positive?(state.batch_size) and positive?(state.timeout),
         do: {:ok, state},
         else: {:error, :invalid_background_run_recovery_config}
    else
      {:error, :invalid_background_run_recovery_config}
    end
  end

  defp valid_run_options?(opts) do
    valid_options?(opts, @run_options) and
      (is_nil(Keyword.get(opts, :jido)) or is_atom(Keyword.get(opts, :jido))) and
      (is_nil(Keyword.get(opts, :now)) or
         (is_integer(Keyword.get(opts, :now)) and Keyword.get(opts, :now) >= 0)) and
      valid_operation_timeout?(Keyword.get(opts, :operation_timeout))
  end

  defp valid_operation_timeout?(nil), do: true
  defp valid_operation_timeout?(:infinity), do: true
  defp valid_operation_timeout?(timeout), do: positive?(timeout)

  defp valid_options?(opts, allowed),
    do: is_list(opts) and Keyword.keyword?(opts) and Keyword.keys(opts) -- allowed == []

  defp positive?(value), do: is_integer(value) and value > 0
end
