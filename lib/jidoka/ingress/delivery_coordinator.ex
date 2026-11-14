defmodule Jidoka.Ingress.DeliveryCoordinator do
  @moduledoc """
  Delivers durable Inbox items through durable Agent operations.

  The database owns item order and claims. Agent operations use the Inbox item
  ID as their idempotency identity. A coordinator or worker restart can resume
  the same claim without applying the Signal twice.
  """

  use GenServer

  require Logger

  alias Jidoka.Agents
  alias Jidoka.Ingress.{Delivery, Store}

  @default_poll_interval 1_000
  @default_lease_ms 60_000
  @default_batch_size 100
  @default_operation_timeout 55_000
  @default_operation_poll_interval 25
  @default_retry_delay 1_000
  @completion_margin 5_000
  @task_supervisor Jidoka.Ingress.DeliveryTaskSupervisor
  @startup_options [
    :name,
    :enabled,
    :poll_interval,
    :lease_ms,
    :batch_size,
    :operation_timeout,
    :operation_poll_interval,
    :retry_delay_ms
  ]
  @config_options @startup_options -- [:name]
  @run_options [
    :jido,
    :timeout,
    :on_step,
    :context,
    :operation_timeout,
    :operation_poll_interval,
    :retry_delay_ms
  ]
  @invalid_config :invalid_inbox_delivery_coordinator_config
  @invalid_run_options :invalid_inbox_delivery_options

  @doc "Starts the automatic durable Inbox delivery coordinator."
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

  @doc "Runs one bounded Inbox delivery poll."
  @spec run_once(GenServer.server(), keyword()) :: {:ok, map()} | {:error, term()}
  def run_once(server \\ __MODULE__, opts \\ []) do
    with :ok <- validate_run_options(opts) do
      GenServer.call(server, {:run_once, opts}, call_timeout(opts))
    end
  end

  @doc "Wakes an idle coordinator after durable Inbox state changes."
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

      {%{batch_ref: batch_ref}, in_flight} ->
        state = %{state | in_flight: in_flight}
        result = {:error, {:inbox_delivery_worker_exit, reason}}
        {:noreply, record_task_result(state, batch_ref, result)}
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
    current_time = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    case Store.pending_agent_ids(current_time, state.batch_size) do
      {:ok, agent_ids} ->
        batch_ref = make_ref()

        batch = %{
          from: from,
          automatic?: automatic?,
          pending: 0,
          summary: %{
            candidates: length(agent_ids),
            waiting: 0,
            claimed: 0,
            delivered: 0,
            dead_letter: 0,
            deferred: 0,
            stale: 0,
            failed: 0
          }
        }

        state = put_in(state.batches[batch_ref], batch)
        state = Enum.reduce(agent_ids, state, &claim_and_start(&1, &2, batch_ref, opts))

        case state.batches[batch_ref].pending do
          0 -> complete_batch(state, batch_ref, :return)
          _pending -> {:noreply, state}
        end

      {:error, _reason} = error ->
        {:reply, error, state}
    end
  end

  defp claim_and_start(agent_id, state, batch_ref, opts) do
    with {:ok, inbox} <- Store.get_inbox(agent_id) do
      agent_status = Agents.agent_status(agent_id)

      cond do
        is_binary(inbox.current_item_id) ->
          start_claim(agent_id, state, batch_ref, opts)

        agent_status == :ready ->
          start_claim(agent_id, state, batch_ref, opts)

        agent_status in [:disabled, :pending] ->
          record_immediate(state, batch_ref, {:ok, :waiting})

        agent_status == :not_found ->
          record_immediate(state, batch_ref, {:ok, :stale})

        match?({:error, _reason}, agent_status) ->
          record_immediate(state, batch_ref, agent_status)

        true ->
          record_immediate(state, batch_ref, {:error, :agent_status_unavailable})
      end
    else
      {:error, reason} -> record_immediate(state, batch_ref, {:error, reason})
    end
  end

  defp start_claim(agent_id, state, batch_ref, opts) do
    claim_opts = [lease_ms: state.lease_ms, resume?: true]

    case Store.claim_next(agent_id, claim_opts) do
      {:ok, %{claim_id: _claim_id} = claim} ->
        delivery_opts =
          opts
          |> Keyword.take(@run_options)
          |> Keyword.put_new(:operation_timeout, state.operation_timeout)
          |> Keyword.put_new(:operation_poll_interval, state.operation_poll_interval)
          |> Keyword.put_new(:retry_delay_ms, state.retry_delay_ms)

        task =
          Task.Supervisor.async_nolink(@task_supervisor, fn ->
            Delivery.dispatch(claim, delivery_opts)
          end)

        state
        |> put_in([:in_flight, task.ref], %{batch_ref: batch_ref, pid: task.pid})
        |> update_in([:batches, batch_ref, :pending], &(&1 + 1))
        |> update_in([:batches, batch_ref, :summary, :claimed], &(&1 + 1))

      {:ok, result} when result in [:empty, :busy] ->
        record_immediate(state, batch_ref, {:ok, :stale})

      {:error, :inbox_paused} ->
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

  defp add_result(summary, {:ok, result})
       when result in [:waiting, :delivered, :dead_letter, :deferred, :stale],
       do: Map.update!(summary, result, &(&1 + 1))

  defp add_result(summary, {:error, _reason}),
    do: Map.update!(summary, :failed, &(&1 + 1))

  defp complete_batch(state, batch_ref, mode) do
    {batch, batches} = Map.pop!(state.batches, batch_ref)
    result = {:ok, batch.summary}
    if mode == :send and batch.from, do: GenServer.reply(batch.from, result)

    state = %{state | batches: batches}
    state = if mode == :send, do: after_batch(state, batch.automatic?, result), else: state
    {:reply, result, state}
  end

  defp defer_poll(state, true), do: {:noreply, %{state | poll_pending: true}}
  defp defer_poll(state, false), do: {:reply, {:error, :inbox_delivery_poll_in_progress}, state}

  defp after_batch(%{poll_pending: true} = state, _automatic?, _result) do
    state
    |> Map.put(:poll_pending, false)
    |> schedule_poll(0)
  end

  defp after_batch(state, true, result), do: schedule_next_poll(state, result)
  defp after_batch(state, false, _result), do: state

  defp schedule_next_poll(state, {:ok, _summary}) do
    case Store.pending?() do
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

  defp emit_result(result) do
    :telemetry.execute(
      [:jidoka, :ingress, :delivery],
      %{count: 1},
      %{result: result_category(result)}
    )

    case result do
      {:error, reason} -> Logger.warning("Agent Inbox delivery failed: #{inspect(reason)}")
      _result -> :ok
    end
  end

  defp result_category({:ok, result}), do: result
  defp result_category({:error, _reason}), do: :failed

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
        operation_timeout:
          Keyword.get(
            opts,
            :operation_timeout,
            Keyword.get(config, :operation_timeout, @default_operation_timeout)
          ),
        operation_poll_interval:
          Keyword.get(
            opts,
            :operation_poll_interval,
            Keyword.get(config, :operation_poll_interval, @default_operation_poll_interval)
          ),
        retry_delay_ms:
          Keyword.get(
            opts,
            :retry_delay_ms,
            Keyword.get(config, :retry_delay_ms, @default_retry_delay)
          ),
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
      positive_integer?(state.operation_timeout) and
      positive_integer?(state.operation_poll_interval) and
      positive_integer?(state.retry_delay_ms) and state.operation_timeout < state.lease_ms
  end

  defp validate_run_options(opts) when is_list(opts) do
    valid? =
      valid_options?(opts, @run_options) and valid_jido?(Keyword.get(opts, :jido)) and
        valid_timeout?(Keyword.get(opts, :timeout)) and
        valid_callback?(Keyword.get(opts, :on_step)) and
        valid_context?(Keyword.get(opts, :context)) and
        valid_positive_option(opts, :operation_timeout) and
        valid_positive_option(opts, :operation_poll_interval) and
        valid_positive_option(opts, :retry_delay_ms)

    if valid?, do: :ok, else: {:error, @invalid_run_options}
  end

  defp validate_run_options(_opts), do: {:error, @invalid_run_options}

  defp valid_options?(opts, allowed),
    do: Keyword.keyword?(opts) and Keyword.keys(opts) -- allowed == []

  defp valid_jido?(nil), do: true
  defp valid_jido?(value), do: is_atom(value)
  defp valid_timeout?(nil), do: true
  defp valid_timeout?(value), do: positive_integer?(value)
  defp valid_callback?(nil), do: true
  defp valid_callback?(value), do: is_function(value, 2)
  defp valid_context?(nil), do: true
  defp valid_context?(value), do: is_map(value) and not is_struct(value)

  defp valid_positive_option(opts, key) do
    case Keyword.get(opts, key) do
      nil -> true
      value -> positive_integer?(value)
    end
  end

  defp positive_integer?(value), do: is_integer(value) and value > 0

  defp call_timeout(opts) do
    Keyword.get(opts, :operation_timeout, @default_operation_timeout) + @completion_margin
  end

  defp batch_active?(state), do: map_size(state.batches) > 0
end
