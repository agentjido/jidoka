defmodule Jidoka.Runtime.Delivery do
  @moduledoc false

  use GenServer

  alias Jido.AgentServer
  alias Jido.AgentServer.{Pending, Status, TurnResult}
  alias Jidoka.Runtime.{Conversation, Instance, Store}

  @task_supervisor Jidoka.Runtime.Tasks
  @max_workers 8
  @scan_ms 250
  @held_ms 5_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def run(agent_id, operation) do
    GenServer.call(__MODULE__, {:run, agent_id, operation}, :infinity)
  catch
    :exit, _reason -> {:error, :agent_runtime_unavailable}
  end

  def wake do
    if pid = Process.whereis(__MODULE__), do: send(pid, :wake)
    :ok
  end

  @impl true
  def init(_opts) do
    # Let an in-progress database scan finish on normal supervisor shutdown.
    Process.flag(:trap_exit, true)
    send(self(), :scan)
    {:ok, %{jobs: %{}, agents: MapSet.new(), cursor: nil}}
  end

  @impl true
  def handle_call({:run, agent_id, operation}, from, state) do
    if available?(state, agent_id) do
      {:noreply, start_job(state, agent_id, operation, from)}
    else
      {:reply, {:error, :agent_busy}, state}
    end
  end

  @impl true
  def handle_info(:scan, state) do
    Process.send_after(self(), :scan, @scan_ms)
    {:noreply, scan(state)}
  end

  def handle_info(:wake, state), do: {:noreply, scan(state)}

  def handle_info({ref, result}, state) when is_reference(ref) and is_map_key(state.jobs, ref) do
    {:noreply, update_in(state.jobs[ref], &Map.put(&1, :result, result))}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state)
      when is_map_key(state.jobs, ref) do
    {job, jobs} = Map.pop(state.jobs, ref)

    if job.from do
      GenServer.reply(job.from, Map.get(job, :result, {:error, :agent_runtime_unavailable}))
    end

    {:noreply, %{state | jobs: jobs, agents: MapSet.delete(state.agents, job.agent_id)}}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp available?(state, id), do: map_size(state.jobs) < @max_workers and id not in state.agents

  defp start_job(state, id, operation, from) do
    task = Task.Supervisor.async_nolink(@task_supervisor, operation)
    job = %{agent_id: id, from: from}
    %{state | jobs: Map.put(state.jobs, task.ref, job), agents: MapSet.put(state.agents, id)}
  end

  defp scan(state) when map_size(state.jobs) == @max_workers, do: state

  defp scan(state) do
    case Store.runnable(200, state.cursor) do
      {:ok, []} ->
        %{state | cursor: nil}

      {:ok, inboxes} ->
        Enum.reduce_while(inboxes, state, fn inbox, current ->
          cond do
            map_size(current.jobs) == @max_workers ->
              {:halt, current}

            available?(current, inbox.agent_id) ->
              current = %{current | cursor: inbox.agent_id}
              {:cont, start_job(current, inbox.agent_id, fn -> deliver(inbox.agent_id) end, nil)}

            true ->
              {:cont, %{current | cursor: inbox.agent_id}}
          end
        end)

      {:error, reason} ->
        :telemetry.execute([:jidoka, :runtime, :scan_error], %{count: 1}, %{reason: reason})
        state
    end
  end

  defp deliver(id) do
    with {:ok, binding} <- Store.find_binding(id),
         {:ok, binding} <- Instance.finish_apply(binding),
         {:ok, item} when not is_nil(item) <- Store.head(id),
         true <- due?(item),
         {:ok, address} <- Instance.checkpoint(binding) do
      advance(binding, item, address)
    end
  end

  defp due?(item), do: DateTime.compare(item.available_at, DateTime.utc_now()) != :gt

  defp advance(_binding, %{ack_pending: true} = item, address), do: acknowledge(item, address)
  defp advance(_binding, %{state: :claimed} = item, address), do: recover(item, address)
  defp advance(%{status: :paused}, _item, _address), do: :ok

  defp advance(_binding, %{state: :available} = item, address) do
    with {:ok, worker} <- Instance.worker(address),
         {:ok, item} <- Store.begin_submission(item, %{}) do
      with {:ok, signal} <- signal(item),
           {:ok, metadata, context} <- Conversation.submission(item),
           {:ok, item} <- Store.record_submission(item, metadata) do
        submit(worker, item, address, signal, context)
      else
        {:error, :invalid_session} -> Store.reject(item, :invalid_session)
        {:error, :invalid_inbox_signal} -> Store.reject(item, :invalid_inbox_signal)
        {:error, _} = error -> error
      end
    end
  end

  defp signal(%{session_id: nil, envelope: envelope}) do
    case Jido.Signal.Codec.from_map(envelope) do
      {:ok, signal} -> {:ok, signal}
      {:error, _} -> {:error, :invalid_inbox_signal}
    end
  end

  defp signal(item) do
    Jido.Signal.new("jido.ai.request", %{input: item.envelope["data"]["input"]},
      id: item.id,
      source: item.signal_source,
      time: item.received_at
    )
  end

  defp submit(worker, item, address, signal, context) do
    case AgentServer.submit(worker, signal,
           turn_id: item.id,
           result_handoff: true,
           admission_timeout: 500,
           context: context
         ) do
      %Pending{} = pending ->
        case AgentServer.await(pending, 100) do
          {:ok, %TurnResult{status: :waiting}} ->
            Store.mark(item, "waiting", @scan_ms)

          {:ok, %TurnResult{}} ->
            recover(item, address)

          {:error, reason}
          when reason in [:admission_timeout, :quiesced, :result_acknowledgement_required] ->
            Store.release(item)

          {:error, :timeout} ->
            AgentServer.abandon(pending)
            Store.mark(item, "submitting", @scan_ms)

          {:error, _reason} ->
            recover(item, address)
        end

      {:error, %Jido.Error.ValidationError{}} ->
        Store.reject(item, :invalid_inbox_signal)

      {:error, _reason} ->
        recover(item, address)
    end
  end

  defp recover(item, address) do
    case Instance.result(address, item.id) do
      {:ok, result} ->
        settle(item, address, result)

      {:error, :not_found} ->
        inspect_turn(item, address)

      {:error, _reason} ->
        hold(item, :result_unavailable)
    end
  end

  defp inspect_turn(item, address) do
    case Instance.jido_status(address) do
      %Status{active_turn_id: id, residency: :passivated} when id == item.id ->
        case Instance.worker(address) do
          {:ok, _} -> Store.mark(item, "running", @scan_ms)
          {:error, _} -> hold(item, :turn_restore_unavailable)
        end

      %Status{active_turn_id: id, work_state: :waiting} when id == item.id ->
        Store.mark(item, "waiting", @scan_ms)

      %Status{active_turn_id: id} when id == item.id ->
        Store.mark(item, "running", @scan_ms)

      %Status{
        work_state: :idle,
        effects: :none,
        queue_depth: 0,
        ready?: ready?,
        residency: residency
      }
      when ready? or residency == :passivated ->
        fence_admission(item, address)

      _ ->
        hold(item, :turn_state_uncertain)
    end
  end

  defp fence_admission(item, address) do
    # The previous task has exited or this task owns the submission. Stop the
    # exact activation before retrying an OTP request that may still be queued.
    with :ok <- Instance.stop(address) do
      case Instance.result(address, item.id) do
        {:ok, result} ->
          settle(item, address, result)

        {:error, :not_found} ->
          case Instance.jido_status(address) do
            %Status{residency: :passivated, active_turn_id: nil, admission: :quiesced} ->
              Store.release(item)

            _ ->
              hold(item, :turn_state_uncertain)
          end

        {:error, _reason} ->
          hold(item, :result_unavailable)
      end
    else
      {:error, _reason} -> hold(item, :admission_fence_unavailable)
    end
  end

  defp settle(item, address, result) do
    case Store.settle(item, result) do
      {:ok, settled} -> acknowledge(settled, address)
      {:error, reason} -> hold(item, reason)
    end
  end

  defp acknowledge(item, address) do
    case Instance.acknowledge(address, item.id) do
      :ok ->
        Store.acknowledged(item)

      {:error, reason} ->
        :telemetry.execute([:jidoka, :runtime, :ack_retry], %{count: 1}, %{
          agent_id: item.agent_id,
          item_id: item.id,
          reason: public_reason(reason)
        })

        Store.mark(item, "settled", @held_ms)
    end
  end

  defp hold(item, reason) do
    :telemetry.execute([:jidoka, :runtime, :held], %{count: 1}, %{
      agent_id: item.agent_id,
      item_id: item.id,
      reason: public_reason(reason)
    })

    Store.mark(item, "held", @held_ms)
  end

  defp public_reason(reason) when is_atom(reason), do: reason
  defp public_reason(_reason), do: :runtime_unavailable
end
