defmodule Jidoka.Storage.TurnHistory.Postgres do
  @moduledoc false

  alias Ecto.Adapters.SQL
  alias Jidoka.Storage.Database
  alias Jidoka.Storage.TurnHistory.Schema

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

  @doc "Searches the full Agent history or the recent room history."
  def search(scope, options) do
    {source, agent} = search_source(scope.agent_id)

    sql = """
    SELECT #{@select}, body
    FROM (#{source}) AS history
    WHERE strpos(lower(coalesce(name, '') || ' ' || body), lower($2)) > 0
    ORDER BY at DESC, entry_id
    LIMIT $3 OFFSET $4
    """

    query(sql, [scope.room_id, options.terms, options.limit, options.offset] ++ agent)
  end

  @doc "Reads Session entries within the given room and Agent scope."
  def read(scope, options) do
    {agent_filter, agent} = agent_filter(scope.agent_id)

    sql = """
    SELECT #{@select}, body
    FROM #{@table}
    WHERE room_id = $1 AND session_id = $2 AND sequence >= $3
      AND ($4 = 0 OR sequence = $3)
      #{agent_filter}
    ORDER BY sequence
    LIMIT $5
    """

    query(sql, [
      scope.room_id,
      options.session_id,
      options.from_sequence,
      options.text_offset,
      options.limit
      | agent
    ])
  end

  defp search_source(nil) do
    {"""
     SELECT #{@select}, body FROM #{@table}
     WHERE room_id = $1
     ORDER BY at DESC, entry_id
     LIMIT #{Schema.room_search_limit()}
     """, []}
  end

  defp search_source(agent_id) do
    {"SELECT #{@select}, body FROM #{@table} WHERE room_id = $1 AND agent_id = $5", [agent_id]}
  end

  defp agent_filter(nil), do: {"", []}
  defp agent_filter(agent_id), do: {"AND agent_id = $6", [agent_id]}

  defp query(sql, params) do
    case SQL.query(Database.repo(), sql, params, log: false, timeout: 1_500) do
      {:ok, %{rows: rows}} ->
        {:ok, Enum.map(rows, &Map.new(Enum.zip(Schema.result_columns(), &1)))}

      {:error, _reason} ->
        {:error, :history_unavailable}
    end
  rescue
    _error in DBConnection.ConnectionError -> {:error, :history_unavailable}
  end
end
