defmodule Jidoka.Storage.TurnHistory.Schema do
  @moduledoc false

  @columns ~w(entry_id room_id agent_id session_id turn_id sequence at kind name body)a
  @result_columns [
    :entry_id,
    :agent_id,
    :session_id,
    :turn_id,
    :sequence,
    :at,
    :kind,
    :name,
    :body
  ]

  @doc "Returns the local index file and its SQLite sidecar paths."
  def files(database) do
    path = Path.rootname(database) <> ".history.sqlite3"
    [path, path <> "-wal", path <> "-shm", path <> "-tshm"]
  end

  @doc "Returns the maximum number of recent entries inspected by a room-wide text search."
  def room_search_limit, do: 2_000

  @doc "Lists the stored entry columns in write order."
  def columns, do: @columns
  @doc "Lists the columns returned by history queries."
  def result_columns, do: @result_columns
end
