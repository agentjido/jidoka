defmodule Jidoka.Storage.TurnHistory.Postgres do
  @moduledoc false

  alias Jidoka.Storage.{Database, TurnHistory}

  @table "jidoka_history_entries"
  @select "entry_id, agent_id, session_id, turn_id, sequence, at, kind, name"

  @doc "Uses the existing Server index created by the database migration."
  def prepare(_requeue), do: :ok

  @doc "Saves a batch without duplicating entries on retry."
  def save(entries) do
    Database.repo().insert_all(@table, entries,
      on_conflict: :nothing,
      conflict_target: [:session_id, :sequence],
      log: false
    )

    :ok
  rescue
    _error in [DBConnection.ConnectionError, Postgrex.Error] -> {:error, :history_unavailable}
  end

  @doc "Searches entries within the given room and Agent scope."
  def search(scope, options) do
    sql = """
    SELECT #{@select}, body
    FROM #{@table}
    WHERE room_id = $1 AND ($2::text IS NULL OR agent_id = $2)
      AND strpos(lower(coalesce(name, '') || ' ' || body), lower($3)) > 0
    ORDER BY at DESC, entry_id
    LIMIT $4 OFFSET $5
    """

    query(sql, [scope.room_id, scope.agent_id, options.terms, options.limit, options.offset])
  end

  @doc "Reads Session entries within the given room and Agent scope."
  def read(scope, options) do
    sql = """
    SELECT #{@select}, body
    FROM #{@table}
    WHERE room_id = $1 AND ($2::text IS NULL OR agent_id = $2)
      AND session_id = $3 AND sequence >= $4
      AND ($5 = 0 OR sequence = $4)
    ORDER BY sequence
    LIMIT $6
    """

    query(sql, [
      scope.room_id,
      scope.agent_id,
      options.session_id,
      options.from_sequence,
      options.text_offset,
      options.limit
    ])
  end

  defp query(sql, params) do
    case Ecto.Adapters.SQL.query(Database.repo(), sql, params, log: false, timeout: 1_500) do
      {:ok, %{rows: rows}} ->
        {:ok, Enum.map(rows, &Map.new(Enum.zip(TurnHistory.result_columns(), &1)))}

      {:error, _reason} ->
        {:error, :history_unavailable}
    end
  rescue
    _error in DBConnection.ConnectionError -> {:error, :history_unavailable}
  end
end
