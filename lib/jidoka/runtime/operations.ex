defmodule Jidoka.Runtime.Operations do
  @moduledoc false

  alias Jido.AgentServer
  alias Jido.AgentServer.Status
  alias Jido.Exec.Wait
  alias Jidoka.Runtime.{Instances, SessionStore, WorkStore}

  @instance Jidoka.Jido

  # Keep only what SessionTurn needs to copy the retained reply. In particular,
  # a read by operation ID cannot reconstruct or dispatch the original Signal.
  @doc "Keeps the input and Signal type needed to save a retained result after a restart."
  def prepare(write, signal, input, definition, opts) do
    if opts[:operation] do
      operation = %{"type" => signal.type, "input" => input, "definition_id" => definition}
      Map.put(write, :operation, operation)
    else
      write
    end
  end

  @doc "Removes temporary recovery data before writing the final Session metadata."
  def saved_request(%{"operation" => operation} = request) do
    Map.put(request, "operation", Map.take(operation, ["definition_id"]))
  end

  def saved_request(request), do: request

  @doc "Indexes the open waits without their private match data."
  def record_wait(agent, turn, result) do
    with :ok <- WorkStore.waiting(agent, turn, projection(result.turn_id, result)) do
      SessionStore.notify_work(agent, turn)
    end
  end

  defp projection(id, result) do
    %{
      "turn_id" => id,
      "revision" => result.persistence_revision,
      "waits" => Enum.map(result.waits, &project/1)
    }
  end

  # An event's match can contain private request data. Only expose the authored
  # path and event names to the policy. A timer has no event name.
  defp project(%Wait{} = wait) do
    %{
      "id" => wait.id,
      "path" => wait.path,
      "events" => for(%{event: event} when is_binary(event) <- wait.options, do: event),
      "deadline" => Wait.next_deadline([wait])
    }
  end

  @doc "Reads an operation without changing its Session or submitting work."
  def read(id) do
    case SessionStore.operation(id) do
      {:ok, op, :saved} -> {:ok, op}
      {:ok, op, write} -> pending(op, write)
      error -> error
    end
  end

  @doc "Reports the state of this request only when its Turn matches the work index."
  def pending(op, %{request: %{"phase" => "reserved"}}), do: {:ok, %{op | status: :reserved}}

  def pending(op, _write) do
    with {:ok, row} <- WorkStore.get(op.agent_id) do
      {:ok, pending_status(op, row)}
    end
  end

  # Only a committed Session supplies a terminal result. A retained
  # receipt still needs recovery through get_operation/1.
  defp pending_status(%{turn_id: turn} = op, %{turn_id: turn} = row) do
    case observe(row) do
      %{work_state: state, waits: waits} when state in [:waiting, :running] ->
        %{op | status: state, waits: waits}

      _ ->
        op
    end
  end

  defp pending_status(op, _row), do: op

  @doc "Repairs a missing wait projection after an interrupted dispatch or answer."
  def recover_wait(op) do
    with {:ok, row} <- WorkStore.get(op.agent_id),
         true <- row.turn_id == op.turn_id,
         {:ok, address} <- Jido.agent_address(@instance, op.agent_id),
         %Status{active_turn_id: id} = status <- Jido.status(@instance, address),
         true <- matches_turn?(row, id) do
      recover_status(op, row, address, status)
    else
      _ -> {:ok, op}
    end
  end

  defp recover_status(
         op,
         row,
         address,
         %Status{work_state: :waiting, residency: :passivated} = status
       ) do
    case open_waits(row, status) do
      [] ->
        with :ok <- Instances.verify(address),
             {:ok, worker} <- Jido.activate_agent(@instance, address),
             :ok <- AgentServer.await_ready(worker) do
          refresh_wait(op, row, restored_status(worker, 20))
        end

      waits ->
        waiting(op, status.active_turn_id, waits)
    end
  end

  defp recover_status(op, row, _address, status), do: refresh_wait(op, row, status)

  # Startup can finish before the saved Turn restores its waits. Give it up
  # to 200 ms to settle. A longer recovery remains visible as running.
  defp restored_status(worker, retries) do
    case AgentServer.status(worker) do
      %Status{work_state: :running} when retries > 0 ->
        Process.sleep(10)
        restored_status(worker, retries - 1)

      status ->
        status
    end
  end

  defp refresh_wait(op, row, %Status{work_state: :running, active_turn_id: id}) do
    if matches_turn?(row, id), do: {:ok, %{op | status: :running}}, else: {:ok, op}
  end

  defp refresh_wait(op, row, %Status{work_state: :waiting, active_turn_id: id} = status) do
    if matches_turn?(row, id) do
      projection = projection(id, status)

      with :ok <- save_projection(op, row, projection) do
        waiting(op, id, projection["waits"])
      end
    else
      {:ok, op}
    end
  end

  defp refresh_wait(op, _row, _status), do: {:ok, op}

  defp save_projection(_op, %{waiting: projection}, projection), do: :ok

  defp save_projection(op, _row, projection),
    do: WorkStore.waiting(op.agent_id, op.turn_id, projection)

  defp waiting(op, turn, waits) do
    {:ok, %{op | status: :waiting, waits: wait_views(turn, waits)}}
  end

  # Passivated status omits wait IDs. The Turn can be unchanged across
  # consecutive waits. Trust the stored IDs only for the same checkpoint.
  @doc "Combines the work index with current Jido status without activating the Agent."
  def observe(row) do
    case Jido.agent_address(@instance, row.agent_id) do
      {:ok, address} -> observe(row, address)
      {:error, _} -> unavailable(row)
    end
  catch
    :exit, _ -> unavailable(row)
  end

  defp observe(%{work_state: state} = row, address) when state in ["submitted", "waiting"] do
    case Jido.status(@instance, address) do
      %Status{} = status -> active(row, status, address)
      {:error, _} -> unavailable(row)
    end
  end

  defp observe(row, address) do
    residency =
      case Jido.resolve_agent(@instance, address) do
        {:ok, _} -> :active
        {:error, :not_found} -> :passivated
        {:error, :recovering} -> :activating
        {:error, :passivating} -> :passivating
        _ -> :unavailable
      end

    view(row, residency, state(row.work_state), [])
  end

  defp active(row, %Status{active_turn_id: turn, work_state: state} = status, address) do
    cond do
      state == :waiting and matches_turn?(row, turn) ->
        waits = open_waits(row, status)
        view(row, status.residency, :waiting, waits)

      state == :running and matches_turn?(row, turn) ->
        view(row, status.residency, :running, [])

      true ->
        retained(row, status.residency, address)
    end
  end

  defp matches_turn?(row, turn) do
    turn == (row.waiting["turn_id"] || row.turn_id)
  end

  defp open_waits(row, %{residency: :passivated} = status) do
    if row.waiting["revision"] == status.persistence_revision,
      do: Map.get(row.waiting, "waits", []),
      else: []
  end

  defp open_waits(_row, status), do: Enum.map(status.waits, &project/1)

  defp retained(row, residency, address) do
    case Jido.turn_result(@instance, address, {:chain, row.turn_id}) do
      {:ok, %{status: :committed}} ->
        view(%{row | last_outcome: "completed"}, residency, :completed, [])

      {:ok, %{status: status}} when status in [:failed, :timed_out, :cancelled] ->
        view(%{row | last_outcome: Atom.to_string(status)}, residency, :failed, [])

      _ ->
        view(row, residency, :unknown, [])
    end
  end

  defp state("idle"), do: :idle
  defp state("completed"), do: :completed
  defp state("failed"), do: :failed
  defp state(_), do: :unknown

  defp unavailable(row), do: view(row, :unavailable, state(row.work_state), [])

  defp wait_views(turn, waits) do
    for wait <- waits do
      %{
        id: wait["id"],
        turn_id: turn,
        path: wait["path"],
        events: wait["events"],
        deadline: wait["deadline"]
      }
    end
  end

  defp view(row, residency, state, waits) do
    waits = wait_views(row.waiting["turn_id"] || row.turn_id, waits)
    deadlines = for %{deadline: at} when is_integer(at) <- waits, do: at

    row
    |> Map.take([
      :agent_id,
      :definition_id,
      :definition_version,
      :turn_id,
      :last_outcome,
      :session_id
    ])
    |> Map.merge(%{
      residency: residency,
      work_state: state,
      waits: waits,
      next_wake: Enum.min(deadlines, fn -> nil end)
    })
  end
end
