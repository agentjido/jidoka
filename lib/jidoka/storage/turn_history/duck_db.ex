defmodule Jidoka.Storage.TurnHistory.DuckDB do
  @moduledoc false

  if Application.compile_env(:jidoka, [:storage, :target], :server) == :desktop do
    use GenServer

    alias Jidoka.Storage.TurnHistory

    @select ~s(entry_id, agent_id, session_id, turn_id, sequence, "at", kind, name)
    @schema """
    CREATE TABLE IF NOT EXISTS entries (
      entry_id VARCHAR NOT NULL UNIQUE,
      room_id VARCHAR NOT NULL,
      agent_id VARCHAR NOT NULL,
      session_id VARCHAR NOT NULL,
      turn_id VARCHAR NOT NULL,
      sequence BIGINT NOT NULL,
      "at" BIGINT NOT NULL,
      kind VARCHAR NOT NULL,
      name VARCHAR,
      body VARCHAR NOT NULL,
      PRIMARY KEY (session_id, sequence)
    )
    """

    @doc "Starts the owner of the local DuckDB connection."
    def start_link(options), do: GenServer.start_link(__MODULE__, options, name: __MODULE__)

    @doc "Queues older Turns before marking a new local index ready."
    def prepare(requeue) do
      with {:ok, required?} <- call(:rebuild_required?) do
        if required? do
          with :ok <- requeue.(), do: call(:finish_rebuild)
        else
          :ok
        end
      end
    end

    @doc "Writes a batch of entries in one transaction."
    def save(entries), do: call({:save, entries})
    @doc "Searches entries within the given room and Agent scope."
    def search(scope, options), do: call({:search, scope, options})
    @doc "Reads Session entries within the given room and Agent scope."
    def read(scope, options), do: call({:read, scope, options})

    @impl true
    def init(_options) do
      Process.flag(:trap_exit, true)
      {:ok, nil}
    end

    @impl true
    def handle_call(request, from, nil) do
      case open() do
        {:ok, state} -> handle_call(request, from, state)
        {:error, _reason} -> {:reply, {:error, :history_unavailable}, nil}
      end
    end

    def handle_call(:rebuild_required?, _from, {db, conn}) do
      result =
        with {:ok, values} <- rows(conn, "SELECT ready FROM index_state", []),
             do: {:ok, values == []}

      {:reply, result, {db, conn}}
    end

    def handle_call(:finish_rebuild, _from, {db, conn}) do
      {:reply, execute(conn, "INSERT INTO index_state VALUES (true) ON CONFLICT DO NOTHING"),
       {db, conn}}
    end

    def handle_call({:save, entries}, _from, {db, conn}) do
      {:reply, transaction(conn, entries), {db, conn}}
    end

    def handle_call({:search, scope, options}, _from, {db, conn}) do
      sql = """
      SELECT #{@select}, body
      FROM entries
      WHERE room_id = $room AND ($agent::VARCHAR IS NULL OR agent_id = $agent)
        AND contains(lower(coalesce(name, '') || ' ' || body), lower($terms))
      ORDER BY "at" DESC, entry_id
      LIMIT $limit OFFSET $offset
      """

      params = %{
        room: scope.room_id,
        agent: scope.agent_id,
        terms: options.terms,
        limit: options.limit,
        offset: options.offset
      }

      {:reply, query(conn, sql, params), {db, conn}}
    end

    def handle_call({:read, scope, options}, _from, {db, conn}) do
      sql = """
      SELECT #{@select}, body
      FROM entries
      WHERE room_id = $room AND ($agent::VARCHAR IS NULL OR agent_id = $agent)
        AND session_id = $session AND sequence >= $sequence
        AND ($text_offset = 0 OR sequence = $sequence)
      ORDER BY sequence
      LIMIT $limit
      """

      params = %{
        room: scope.room_id,
        agent: scope.agent_id,
        session: options.session_id,
        sequence: options.from_sequence,
        text_offset: options.text_offset,
        limit: options.limit
      }

      {:reply, query(conn, sql, params), {db, conn}}
    end

    @impl true
    def terminate(_reason, nil), do: :ok

    def terminate(_reason, {db, conn}) do
      Duckdbex.release(conn)
      Duckdbex.release(db)
      :ok
    end

    defp call(request) do
      GenServer.call(__MODULE__, request, 1_500)
    catch
      :exit, _reason -> {:error, :history_unavailable}
    end

    defp open do
      [path | _sidecars] = TurnHistory.files(Jidoka.Storage.Database.path())

      with :ok <- File.mkdir_p(Path.dirname(path)),
           {:ok, db} <- Duckdbex.open(),
           {:ok, conn} <- Duckdbex.connection(db) do
        case initialize(conn, path) do
          :ok ->
            {:ok, {db, conn}}

          {:error, _reason} = error ->
            Duckdbex.release(conn)
            Duckdbex.release(db)
            error
        end
      end
    end

    defp initialize(conn, path) do
      with {:ok, encryption} <- encryption(),
           :ok <- execute(conn, "ATTACH #{literal(path)} AS history#{encryption}"),
           :ok <- File.chmod(path, 0o600),
           :ok <- execute(conn, "USE history"),
           :ok <- execute(conn, @schema),
           :ok <-
             execute(conn, "CREATE TABLE IF NOT EXISTS index_state (ready BOOLEAN PRIMARY KEY)") do
        execute(conn, "CREATE INDEX IF NOT EXISTS entries_room_index ON entries (room_id)")
      end
    end

    defp encryption do
      case Application.fetch_env!(:jidoka, Jidoka.Repo.Sqlite)[:encryption] do
        options when is_list(options) ->
          with key when is_binary(key) <- Keyword.get(options, :key) do
            derived =
              :crypto.mac(:hmac, :sha256, key, "jidoka-turn-history-v1")
              |> Base.encode16(case: :lower)

            {:ok, " (ENCRYPTION_KEY #{literal(derived)})"}
          else
            _invalid -> {:error, :history_unavailable}
          end

        disabled when disabled in [false, nil] ->
          {:ok, ""}

        _invalid ->
          {:error, :history_unavailable}
      end
    end

    defp literal(text), do: "'" <> String.replace(text, "'", "''") <> "'"

    defp transaction(conn, entries) do
      with :ok <- execute(conn, "BEGIN TRANSACTION") do
        result =
          with :ok <- insert_rows(conn, entries), do: execute(conn, "COMMIT")

        case result do
          :ok ->
            :ok

          error ->
            _ = execute(conn, "ROLLBACK")
            error
        end
      end
    end

    defp insert_rows(conn, entries) do
      columns = TurnHistory.columns()
      names = Enum.map_join(columns, ", ", &~s("#{&1}"))
      placeholders = Enum.map_join(columns, ", ", fn _ -> "?" end)

      sql =
        "INSERT INTO entries (#{names}) VALUES (#{placeholders}) " <>
          "ON CONFLICT (session_id, sequence) DO NOTHING"

      Enum.reduce_while(entries, :ok, fn entry, :ok ->
        case execute(conn, sql, Enum.map(columns, &Map.fetch!(entry, &1))) do
          :ok -> {:cont, :ok}
          error -> {:halt, error}
        end
      end)
    end

    defp query(conn, sql, params) do
      with {:ok, rows} <- rows(conn, sql, params) do
        {:ok, Enum.map(rows, &Map.new(Enum.zip(TurnHistory.result_columns(), &1)))}
      end
    end

    defp rows(conn, sql, params) do
      case Duckdbex.query(conn, sql, params) do
        {:ok, result} ->
          values = Duckdbex.fetch_all(result)
          Duckdbex.release(result)
          {:ok, values}

        {:error, _reason} ->
          {:error, :history_unavailable}
      end
    end

    defp execute(conn, sql, params \\ []) do
      case Duckdbex.query(conn, sql, params) do
        {:ok, result} ->
          Duckdbex.release(result)
          :ok

        {:error, _reason} ->
          {:error, :history_unavailable}
      end
    end
  end
end
