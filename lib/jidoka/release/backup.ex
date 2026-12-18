defmodule Jidoka.Release.Backup do
  @moduledoc """
  Creates and restores validated SQLite backups for the Desktop artifact.

  Sediment backups checkpoint Turso and copy its database file. This keeps an
  encrypted database encrypted. Other SQLite adapters use `VACUUM INTO`.
  Restore uses a validated staging file and keeps the replaced database set in
  quarantine.
  """

  alias Ecto.Adapters.SQL
  alias Jidoka.Release.{DataLock, Schema}

  @doc "Creates and validates a new backup without replacing an older backup."
  @spec create(keyword()) :: {:ok, map()} | {:error, term()}
  def create(opts \\ []) do
    repo = Keyword.get(opts, :repo, Jidoka.Storage.repo())
    database = Keyword.get(opts, :database, Jidoka.Storage.database_path())
    destination = Keyword.get(opts, :destination) || default_destination(database)
    temporary = destination <> ".tmp-#{System.unique_integer([:positive])}"

    try do
      with true <- File.exists?(database) || {:error, :database_missing},
           :ok <- ensure_missing(destination),
           :ok <- File.mkdir_p(Path.dirname(destination)),
           :ok <- source_integrity(repo),
           :ok <- ensure_space(database, destination, opts),
           :ok <- snapshot(repo, database, temporary),
           :ok <- validate(temporary, validation_opts(repo, opts)),
           :ok <- File.chmod(temporary, 0o600),
           :ok <- File.rename(temporary, destination) do
        {:ok, manifest(destination)}
      else
        {:error, _reason} = error -> error
        false -> {:error, :database_missing}
      end
    rescue
      _exception -> {:error, :backup_failed}
    after
      if File.exists?(temporary), do: File.rm(temporary)
    end
  end

  @doc "Validates a backup through a separate read-only SQLite connection."
  @spec validate(Path.t(), keyword()) :: :ok | {:error, term()}
  def validate(path, opts \\ []) when is_binary(path) and is_list(opts) do
    validation = Keyword.get(opts, :validation, :current)
    {engine, open_opts} = validation_engine(opts)

    with true <- File.regular?(path) || {:error, :backup_missing},
         {:ok, connection} <- engine.open(path, open_opts) do
      try do
        result =
          with {:ok, "ok"} <- scalar(engine, connection, "PRAGMA integrity_check"),
               {:ok, catalog} <- Schema.sqlite_catalog(&rows(engine, connection, &1)) do
            Schema.validate(catalog, :desktop, validation)
          end

        case result do
          :ok -> :ok
          _other -> {:error, :invalid_backup}
        end
      after
        engine.close(connection)
      end
    else
      {:error, :backup_missing} = error -> error
      {:error, _reason} -> {:error, :invalid_backup}
      false -> {:error, :backup_missing}
    end
  rescue
    _exception -> {:error, :invalid_backup}
  end

  @doc "Restores a validated backup while the selected Repo is stopped."
  @spec restore(Path.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def restore(source, opts \\ []) when is_binary(source) do
    repo = Keyword.get(opts, :repo, Jidoka.Storage.repo())
    database = Keyword.get(opts, :database, Jidoka.Storage.database_path())

    cond do
      repo == Jidoka.Storage.repo() and Process.whereis(Jidoka.Supervisor) ->
        {:error, :application_running}

      Process.whereis(repo) ->
        {:error, :repo_running}

      true ->
        DataLock.with_lock(database, opts, fn -> restore_stopped(source, opts) end)
    end
  end

  @doc false
  @spec manifest(Path.t()) :: map()
  def manifest(path) do
    %{
      target: :desktop,
      path: path,
      bytes: File.stat!(path).size,
      sha256: file_digest(path),
      created_at: DateTime.utc_now() |> DateTime.to_iso8601()
    }
  end

  defp restore_stopped(source, opts) do
    database = Keyword.get(opts, :database, Jidoka.Storage.database_path())
    state = Path.dirname(database)
    staging = Path.join(state, ".restore-#{System.unique_integer([:positive])}.sqlite3")

    quarantine =
      Path.join(
        state,
        "quarantine-#{DateTime.utc_now() |> Calendar.strftime("%Y%m%dT%H%M%SZ")}-#{System.unique_integer([:positive])}"
      )

    try do
      repo = Keyword.get(opts, :repo, Jidoka.Storage.repo())
      validation_opts = validation_opts(repo, opts)

      with :ok <- validate(source, validation_opts),
           :ok <- File.mkdir_p(state),
           :ok <- File.cp(source, staging),
           :ok <- File.chmod(staging, 0o600),
           :ok <- validate(staging, validation_opts),
           {:ok, moved} <- quarantine_database(database, quarantine),
           :ok <- install_staging(staging, database, quarantine, moved, validation_opts) do
        {:ok, %{database: database, quarantine: quarantine, source_sha256: file_digest(source)}}
      else
        {:error, _reason} = error -> error
      end
    rescue
      _exception -> {:error, :restore_failed}
    after
      if File.exists?(staging), do: File.rm(staging)
    end
  end

  defp quarantine_database(database, quarantine) do
    files = Enum.filter(database_set(database), &File.exists?/1)

    if files == [] do
      {:ok, []}
    else
      quarantine_files(files, database, quarantine)
    end
  end

  defp quarantine_files(files, database, quarantine) do
    with :ok <- File.mkdir_p(quarantine) do
      Enum.reduce_while(files, {:ok, []}, fn path, {:ok, moved} ->
        quarantine_file(path, database, quarantine, moved)
      end)
    end
  end

  defp quarantine_file(path, database, quarantine, moved) do
    target = Path.join(quarantine, Path.basename(path))

    case File.rename(path, target) do
      :ok ->
        {:cont, {:ok, [{target, path} | moved]}}

      {:error, :enoent} when path != database ->
        {:cont, {:ok, moved}}

      {:error, reason} ->
        restore_quarantine(moved)
        {:halt, {:error, {:quarantine_failed, reason}}}
    end
  end

  defp install_staging(staging, database, quarantine, moved, validation_opts) do
    case File.rename(staging, database) do
      :ok ->
        case validate(database, validation_opts) do
          :ok ->
            :ok

          {:error, _reason} = error ->
            Enum.each(database_set(database), &File.rm/1)
            restore_quarantine(moved)
            _ = File.rmdir(quarantine)
            error
        end

      {:error, reason} ->
        restore_quarantine(moved)
        _ = File.rmdir(quarantine)
        {:error, {:restore_install_failed, reason}}
    end
  end

  defp restore_quarantine(moved) do
    Enum.each(moved, fn {quarantined, original} ->
      if File.exists?(quarantined), do: File.rename(quarantined, original)
    end)
  end

  defp source_integrity(repo) do
    case SQL.query(repo, "PRAGMA quick_check", []) do
      {:ok, %{rows: [["ok"]]}} -> :ok
      {:ok, _result} -> {:error, :source_integrity}
      {:error, _reason} -> {:error, :source_integrity}
    end
  end

  defp ensure_missing(path) do
    if File.exists?(path), do: {:error, :backup_exists}, else: :ok
  end

  defp ensure_space(database, destination, opts) do
    source_bytes =
      database
      |> database_set()
      |> Enum.reduce(0, fn path, total ->
        case File.stat(path) do
          {:ok, stat} -> total + stat.size
          {:error, _reason} -> total
        end
      end)

    required = max(source_bytes * 2, 1_048_576)
    available = Keyword.get(opts, :available_bytes) || available_bytes(Path.dirname(destination))

    if is_integer(available) and available >= required,
      do: :ok,
      else: {:error, {:insufficient_space, required}}
  end

  defp available_bytes(path) do
    case System.cmd("df", ["-Pk", path], stderr_to_stdout: true) do
      {output, 0} ->
        output
        |> String.split("\n", trim: true)
        |> List.last()
        |> String.split(~r/\s+/, trim: true)
        |> Enum.at(3)
        |> String.to_integer()
        |> Kernel.*(1024)

      {_output, _status} ->
        0
    end
  rescue
    _exception -> 0
  end

  defp snapshot(repo, database, destination) do
    cond do
      not sediment_repo?(repo) -> vacuum_into(repo, destination)
      repo.config()[:pool_size] != 1 -> {:error, :backup_requires_single_connection}
      true -> repo.checkout(fn -> checkpoint_and_copy(repo, database, destination) end)
    end
  end

  defp checkpoint_and_copy(repo, database, destination) do
    case SQL.query(repo, "PRAGMA wal_checkpoint(TRUNCATE)", []) do
      {:ok, %{rows: [[0, _log_frames, _checkpointed_frames]]}} ->
        File.cp(database, destination)

      {:ok, %{rows: [[_busy, _log_frames, _checkpointed_frames]]}} ->
        {:error, :backup_checkpoint_busy}

      {:ok, _result} ->
        {:error, :backup_checkpoint_failed}

      {:error, _reason} = error ->
        error
    end
  end

  defp vacuum_into(repo, destination) do
    escaped = String.replace(destination, "'", "''")

    case SQL.query(repo, "VACUUM INTO '#{escaped}'", []) do
      {:ok, _result} -> :ok
      {:error, _reason} = error -> error
    end
  end

  defp scalar(engine, connection, sql) do
    with {:ok, statement} <- engine.prepare(connection, sql) do
      try do
        case engine.step(connection, statement) do
          {:row, [value]} -> {:ok, value}
          _other -> {:error, :invalid_result}
        end
      after
        engine.release(connection, statement)
      end
    end
  end

  defp rows(engine, connection, sql) do
    with {:ok, statement} <- engine.prepare(connection, sql) do
      try do
        collect_rows(engine, connection, statement, [])
      after
        engine.release(connection, statement)
      end
    end
  end

  defp collect_rows(engine, connection, statement, rows) do
    case engine.step(connection, statement) do
      {:row, row} -> collect_rows(engine, connection, statement, [row | rows])
      :done -> {:ok, Enum.reverse(rows)}
      _other -> {:error, :invalid_result}
    end
  end

  defp validation_opts(repo, opts) do
    opts
    |> Keyword.take([:validation, :encryption, :experimental])
    |> Keyword.put_new(:repo, repo)
  end

  defp validation_engine(opts) do
    repo = Keyword.get(opts, :repo, Jidoka.Storage.repo())

    if sediment_repo?(repo) do
      config = repo.config()

      open_opts =
        [mode: :readonly]
        |> Keyword.put(:encryption, Keyword.get(opts, :encryption, config[:encryption]))
        |> Keyword.put(
          :experimental,
          Keyword.get(opts, :experimental, config[:experimental] || [])
        )

      {Sediment.Engine, open_opts}
    else
      {Exqlite.Sqlite3, [mode: :readonly]}
    end
  end

  defp default_destination(database) do
    root = database |> Path.dirname() |> Path.dirname()
    timestamp = DateTime.utc_now() |> Calendar.strftime("%Y%m%dT%H%M%SZ")

    Path.join([
      root,
      "backups",
      "jidoka-#{timestamp}-#{System.unique_integer([:positive])}.sqlite3"
    ])
  end

  defp database_set(database) do
    [
      database,
      database <> "-wal",
      database <> "-shm",
      database <> "-tshm",
      Path.rootname(database) <> ".db-log"
    ] ++ Jidoka.Storage.turn_history_files(database)
  end

  defp file_digest(path) do
    digest =
      path
      |> File.stream!(1_048_576, [])
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()

    Base.encode16(digest, case: :lower)
  end

  defp sediment_repo?(repo),
    do:
      Code.ensure_loaded?(repo) and function_exported?(repo, :__adapter__, 0) and
        repo.__adapter__() == Ecto.Adapters.Sediment
end
