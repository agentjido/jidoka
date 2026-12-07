defmodule Jidoka.Storage.TurnHistory do
  @moduledoc false

  alias Jidoka.Storage.TurnHistory.{Postgres, SQLite}

  @target Application.compile_env(:jidoka, [:storage, :target], :server)
  @backend if @target == :desktop, do: SQLite, else: Postgres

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

  if @target == :desktop do
    @doc "Lists the supervised processes required by the compiled backend."
    def children, do: [SQLite]
  else
    @doc "Lists the supervised processes required by the compiled backend."
    def children, do: []
  end

  @doc "Prepares the selected index before processing pending work."
  def prepare(requeue), do: @backend.prepare(requeue)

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

  @doc "Saves committed entries with their Turn and Session identifiers."
  def save(_turn, []), do: :ok

  def save(turn, entries) do
    scope = Map.take(turn, [:room_id, :agent_id, :session_id])
    scope = Map.put(scope, :turn_id, turn.id)
    @backend.save(Enum.map(entries, &Map.merge(&1, scope)))
  end

  @doc "Searches one scope and returns a page of excerpts."
  def search(scope, %{limit: limit, offset: offset, terms: terms} = options) do
    with {:ok, rows} <- @backend.search(scope, %{options | limit: limit + 1}) do
      {page, rest} = Enum.split(rows, limit)
      excerpts = Enum.map(page, &search_result(&1, terms))
      {:ok, %{entries: excerpts, next_offset: if(rest != [], do: offset + limit)}}
    end
  end

  @doc "Reads Session text with sequence and byte cursors."
  def read(scope, %{limit: limit, text_offset: offset} = options) do
    with {:ok, rows} <- @backend.read(scope, %{options | limit: limit + 1}) do
      {page, rest} = Enum.split(rows, limit)
      entries = Enum.map(page, &read_result(&1, offset))
      {:ok, %{entries: entries, next_sequence: if(rest != [], do: hd(rest).sequence)}}
    end
  end

  defp search_result(row, terms) do
    start =
      case Regex.run(Regex.compile!(Regex.escape(terms), "iu"), row.body, return: :index) do
        [{index, _length}] -> max(0, index - 70)
        nil -> 0
      end

    row |> Map.delete(:body) |> Map.put(:excerpt, String.byte_slice(row.body, start, 320))
  end

  defp read_result(row, offset) do
    # Return a byte cursor for entries that exceed the per-entry response limit.
    # Slice from the start first so the cursor always lands on a UTF-8 boundary.
    prefix = String.byte_slice(row.body, 0, offset + 1_024)
    text = String.byte_slice(prefix, offset, 1_024)
    next_offset = byte_size(prefix)

    row
    |> Map.delete(:body)
    |> Map.merge(%{
      text: text,
      next_text_offset:
        if(next_offset > offset and next_offset < byte_size(row.body), do: next_offset)
    })
  end
end
