if Application.compile_env(:jidoka, [:storage, :target], :server) == :desktop do
  defmodule Jidoka.Storage.TurnHistory.SQLite do
    @moduledoc false

    alias Jidoka.Storage.TurnHistory.Schema

    @select "entry_id, agent_id, session_id, turn_id, sequence, at, kind, name"
    @columns Enum.map_join(Schema.columns(), ", ", &to_string/1) <> ", search_text"
    @values "(" <> Enum.map_join(Schema.columns(), ", ", fn _column -> "?" end) <> ", ?)"
    @timeout 1_500

    @schema [
      """
      CREATE TABLE IF NOT EXISTS entries (
        entry_id TEXT NOT NULL UNIQUE,
        room_id TEXT NOT NULL,
        agent_id TEXT NOT NULL,
        session_id TEXT NOT NULL,
        turn_id TEXT NOT NULL,
        sequence INTEGER NOT NULL,
        at INTEGER NOT NULL,
        kind TEXT NOT NULL,
        name TEXT,
        body TEXT NOT NULL,
        search_text TEXT NOT NULL,
        PRIMARY KEY (session_id, sequence)
      )
      """,
      "CREATE INDEX IF NOT EXISTS entries_room_recent ON entries (room_id, at DESC, entry_id)",
      "CREATE INDEX IF NOT EXISTS entries_agent_recent ON entries (room_id, agent_id, at DESC, entry_id)",
      "CREATE TABLE IF NOT EXISTS index_state (ready INTEGER PRIMARY KEY)"
    ]

    @doc "Starts the separate SQLite history pool."
    def child_spec(options) do
      %{id: __MODULE__, start: {__MODULE__, :start_link, [options]}, type: :supervisor}
    end

    @doc "Opens the SQLite history file with the Desktop database encryption settings."
    def start_link(options) do
      config = Application.fetch_env!(:jidoka, Jidoka.Repo.Sqlite)
      [path | _sidecars] = Schema.files(Keyword.fetch!(config, :database))

      with :ok <- File.mkdir_p(Path.dirname(path)) do
        Sediment.start_link(
          name: Keyword.get(options, :name, __MODULE__),
          database: path,
          encryption: encryption(config[:encryption]),
          journal_mode: :wal,
          pool_size: 1,
          after_connect: fn conn -> initialize(conn, path) end
        )
      end
    end

    @doc "Queues older Turns before marking a new local index ready."
    def prepare(requeue, pool \\ __MODULE__) do
      case query(pool, "SELECT ready FROM index_state", []) do
        {:ok, []} ->
          with :ok <- requeue.(),
               {:ok, _rows} <-
                 query(pool, "INSERT INTO index_state VALUES (1) ON CONFLICT DO NOTHING", []) do
            :ok
          end

        {:ok, [[1]]} ->
          :ok

        {:error, _reason} = error ->
          error
      end
    end

    @doc "Writes a Turn atomically and ignores entries already saved on retry."
    def save(entries, pool \\ __MODULE__) do
      case Enum.chunk_every(entries, 250) do
        [] ->
          :ok

        [batch] ->
          insert(pool, batch)

        batches ->
          insert_batches(pool, batches)
      end
    catch
      :exit, _reason -> {:error, :history_unavailable}
    end

    defp insert_batches(pool, batches) do
      case Sediment.transaction(pool, fn conn -> insert_all(conn, batches) end,
             timeout: @timeout,
             mode: :immediate
           ) do
        {:ok, :ok} -> :ok
        {:error, _reason} -> {:error, :history_unavailable}
      end
    end

    @doc "Searches the full Agent history or the recent room history."
    def search(scope, options, pool \\ __MODULE__) do
      {source, agent} = search_source(scope.agent_id)

      sql = """
      SELECT #{@select}, body
      FROM (#{source}) AS history
      WHERE instr(search_text, ?2) > 0
      ORDER BY at DESC, entry_id
      LIMIT ?3 OFFSET ?4
      """

      entries(
        pool,
        sql,
        [scope.room_id, String.downcase(options.terms), options.limit, options.offset] ++ agent
      )
    end

    @doc "Reads Session entries within the given room and Agent scope."
    def read(scope, options, pool \\ __MODULE__) do
      {agent_filter, agent} = agent_filter(scope.agent_id)

      sql = """
      SELECT #{@select}, body
      FROM entries
      WHERE room_id = ?1 AND session_id = ?2 AND sequence >= ?3
        AND (?4 = 0 OR sequence = ?3)
        #{agent_filter}
      ORDER BY sequence
      LIMIT ?5
      """

      entries(pool, sql, [
        scope.room_id,
        options.session_id,
        options.from_sequence,
        options.text_offset,
        options.limit
        | agent
      ])
    end

    defp initialize(conn, path) do
      File.chmod!(path, 0o600)
      Enum.each(@schema, &Sediment.query!(conn, &1))
    end

    defp encryption(options) when is_list(options) do
      key = options |> Keyword.fetch!(:key) |> Base.decode16!(case: :mixed)

      derived =
        :crypto.mac(:hmac, :sha256, key, "jidoka-turn-history-sqlite-v1")
        |> Base.encode16(case: :lower)

      Keyword.replace!(options, :key, derived)
    end

    defp encryption(disabled) when disabled in [false, nil], do: false

    defp search_source(nil) do
      {"""
       SELECT #{@select}, body, search_text FROM entries
       WHERE room_id = ?1
       ORDER BY at DESC, entry_id
       LIMIT #{Schema.room_search_limit()}
       """, []}
    end

    defp search_source(agent_id) do
      {"SELECT #{@select}, body, search_text FROM entries WHERE room_id = ?1 AND agent_id = ?5",
       [agent_id]}
    end

    defp agent_filter(nil), do: {"", []}
    defp agent_filter(agent_id), do: {"AND agent_id = ?6", [agent_id]}

    defp insert_all(conn, batches) do
      Enum.each(batches, fn batch ->
        with {:error, reason} <- insert(conn, batch), do: Sediment.rollback(conn, reason)
      end)

      :ok
    end

    defp insert(pool, entries) do
      values = Enum.map_join(entries, ", ", fn _entry -> @values end)

      params = Enum.flat_map(entries, &insert_values/1)

      sql = """
      INSERT INTO entries (#{@columns}) VALUES #{values}
      ON CONFLICT (session_id, sequence) DO NOTHING
      """

      with {:ok, _rows} <- query(pool, sql, params), do: :ok
    end

    defp insert_values(entry) do
      # SQLite's lower() folds ASCII only. Keep the original text for reads and excerpts.
      search_text = String.downcase((entry.name || "") <> " " <> entry.body)
      Enum.map(Schema.columns(), &Map.fetch!(entry, &1)) ++ [search_text]
    end

    defp entries(pool, sql, params) do
      with {:ok, rows} <- query(pool, sql, params) do
        {:ok, Enum.map(rows, &Map.new(Enum.zip(Schema.result_columns(), &1)))}
      end
    end

    defp query(pool, sql, params) do
      case Sediment.query(pool, sql, params, timeout: @timeout) do
        {:ok, %{rows: rows}} -> {:ok, rows}
        {:error, _reason} -> {:error, :history_unavailable}
      end
    catch
      :exit, _reason -> {:error, :history_unavailable}
    end
  end
end
