defmodule Jidoka.Runtime.WorkStore do
  @moduledoc false

  import Ecto.Query, only: [from: 2, where: 2]

  alias Jidoka.Runtime.{SessionStore, Work}
  alias Jidoka.Storage

  # One row per Address. The Session head is the authority for request identity
  # and the result. The index contains no Signal data, wait matches or replies.
  @fields ~w(agent_id definition_id definition_version binding_digest work_state
             turn_id waiting last_outcome session_id)a
  @errors [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error]

  @doc "Finds the work index entry for an exact Agent ID."
  def get(agent) do
    case Storage.repo().one(from w in Work, where: w.agent_id == ^agent, select: map(w, @fields)) do
      nil -> {:error, :instance_not_found}
      row -> {:ok, row}
    end
  rescue
    _error in @errors -> {:error, :work_store_unavailable}
  end

  @doc "Inserts an idle instance without replacing a prior binding."
  def bind(binding) do
    row = Map.merge(binding, %{work_state: "idle", waiting: %{}})

    case Storage.repo().insert_all(Work, [row],
           on_conflict: :nothing,
           conflict_target: [:agent_id]
         ) do
      {1, _} -> :ok
      {0, _} -> {:error, :instance_conflict}
    end
  rescue
    _error in @errors -> {:error, :work_store_unavailable}
  end

  # Commit the two projections in the same transaction as the Session CAS.
  # No database transaction is held while an Agent runs or waits.
  @doc "Commits the dispatch marker and the work index in one transaction."
  def begin_submission(%{request: %{"operation" => operation}} = write, turn) do
    work = %{
      agent_id: write.agent_id,
      definition_id: operation["definition_id"],
      definition_version: write.request["definition_version"],
      turn_id: turn,
      work_state: "submitted",
      waiting: %{}
    }

    Storage.repo().transact(fn ->
      with {:ok, claimed} <- SessionStore.begin_submission(write, turn),
           :ok <- submit(work) do
        {:ok, claimed}
      end
    end)
  rescue
    _error in @errors -> {:error, :work_store_unavailable}
  end

  def begin_submission(write, turn), do: SessionStore.begin_submission(write, turn)

  defp submit(%{agent_id: agent, definition_id: agent} = work) do
    {1, _} =
      Storage.repo().insert_all(Work, [work],
        on_conflict: {:replace, [:definition_version, :turn_id, :work_state, :waiting]},
        conflict_target: [:agent_id]
      )

    :ok
  end

  defp submit(work) do
    query =
      from w in Work,
        where: w.agent_id == ^work.agent_id and w.definition_id == ^work.definition_id,
        where: w.definition_version == ^work.definition_version and not is_nil(w.binding_digest)

    update(query, turn_id: work.turn_id, work_state: "submitted", waiting: %{})
  end

  @doc "Saves the safe wait fields only while the same Turn is open."
  def waiting(agent, turn, waiting) do
    active(agent, turn) |> update(work_state: "waiting", waiting: waiting)
  rescue
    _error in @errors -> {:error, :work_store_unavailable}
  end

  @doc "Commits the outcome with its Session before notifying subscribers."
  def append(%{request: %{"operation" => _}} = write, turn, session) do
    status = session.metadata["jidoka_headless"]["status"]
    state = if status == "completed", do: "completed", else: "failed"

    outcome =
      if status in ~w(completed failed cancelled timed_out invalid_session_result),
        do: status,
        else: state

    Storage.repo().transact(fn ->
      with :ok <-
             update(active(write.agent_id, turn),
               work_state: state,
               waiting: %{},
               last_outcome: outcome,
               session_id: session.id
             ),
           :ok <- SessionStore.append(Map.put(write, :defer_notification, true), turn, session) do
        {:ok, :saved}
      end
    end)
    |> case do
      {:ok, :saved} ->
        SessionStore.notify_headless(write.agent_id, session.metadata["jidoka_headless"])

      error ->
        error
    end
  rescue
    _error in @errors -> {:error, :work_store_unavailable}
  end

  def append(write, turn, session), do: SessionStore.append(write, turn, session)

  defp active(agent, turn) do
    from w in Work,
      where: w.agent_id == ^agent and w.turn_id == ^turn,
      where: w.work_state in ["submitted", "waiting"]
  end

  defp update(query, fields) do
    case Storage.repo().update_all(query, set: fields) do
      {1, _} -> :ok
      {0, _} -> {:error, :stale_operation}
    end
  end

  @doc "Reads the next batch of possibly open operations in Agent ID order."
  def pending(cursor, limit) do
    from(w in Work, where: w.work_state in ["waiting", "submitted"])
    |> page(cursor, limit)
  end

  @doc "Reads candidate instance rows for a filtered page. Jido supplies the live state."
  def instances(filters, state, cursor, limit) do
    from(w in Work, where: not is_nil(w.binding_digest))
    |> where(^filters)
    |> candidates(state)
    |> page(cursor, limit)
  end

  # Only open rows can change without a host write. Exclude unrelated
  # terminal rows before checking Jido for the current state.
  defp candidates(query, nil), do: query
  defp candidates(query, :idle), do: where(query, work_state: "idle")

  defp candidates(query, state) do
    possible = ["submitted", "waiting", Atom.to_string(state)]
    from w in query, where: w.work_state in ^possible
  end

  defp page(query, cursor, limit) do
    rows =
      from(w in query,
        where: w.agent_id > ^cursor,
        order_by: w.agent_id,
        limit: ^limit,
        select: map(w, @fields)
      )
      |> Storage.repo().all()

    {:ok, rows}
  rescue
    _error in @errors -> {:error, :work_store_unavailable}
  end
end
