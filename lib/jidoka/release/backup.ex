defmodule Jidoka.Release.Backup do
  @moduledoc """
  Creates and restores validated SQLite backups for the Desktop artifact.

  Backups use `VACUUM INTO`, so committed WAL data is included. Restore uses
  a validated staging file and keeps the replaced database set in quarantine.
  """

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
           {:ok, _result} <- vacuum_into(repo, temporary),
           :ok <- validate(temporary, validation_opts(opts)),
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

    with true <- File.regular?(path) || {:error, :backup_missing},
         {:ok, connection} <- Exqlite.Sqlite3.open(path, mode: :readonly) do
      try do
        result =
          with {:ok, "ok"} <- scalar(connection, "PRAGMA integrity_check"),
               {:ok, catalog} <- Schema.sqlite_catalog(&rows(connection, &1)),
               :ok <- Schema.validate(catalog, :desktop, validation) do
            :ok
          end

        case result do
          :ok -> :ok
          _other -> {:error, :invalid_backup}
        end
      after
        Exqlite.Sqlite3.close(connection)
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
      validation_opts = validation_opts(opts)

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
      with :ok <- File.mkdir_p(quarantine) do
        Enum.reduce_while(files, {:ok, []}, fn path, {:ok, moved} ->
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
        end)
      end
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
    case Ecto.Adapters.SQL.query(repo, "PRAGMA quick_check", []) do
      {:ok, %{rows: [["ok"]]}} -> :ok
      {:ok, _result} -> {:error, :source_integrity}
      {:error, _reason} -> {:error, :source_integrity}
    end
  end

  defp ensure_missing(path) do
    if File.exists?(path), do: {:error, :backup_exists}, else: :ok
  end

  defp ensure_space(database, destination, opts) do
    required = max(File.stat!(database).size * 2, 1_048_576)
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

  defp vacuum_into(repo, destination) do
    escaped = String.replace(destination, "'", "''")
    Ecto.Adapters.SQL.query(repo, "VACUUM INTO '#{escaped}'", [])
  end

  defp scalar(connection, sql) do
    with {:ok, statement} <- Exqlite.Sqlite3.prepare(connection, sql) do
      try do
        case Exqlite.Sqlite3.step(connection, statement) do
          {:row, [value]} -> {:ok, value}
          _other -> {:error, :invalid_result}
        end
      after
        Exqlite.Sqlite3.release(connection, statement)
      end
    end
  end

  defp rows(connection, sql) do
    with {:ok, statement} <- Exqlite.Sqlite3.prepare(connection, sql) do
      try do
        collect_rows(connection, statement, [])
      after
        Exqlite.Sqlite3.release(connection, statement)
      end
    end
  end

  defp collect_rows(connection, statement, rows) do
    case Exqlite.Sqlite3.step(connection, statement) do
      {:row, row} -> collect_rows(connection, statement, [row | rows])
      :done -> {:ok, Enum.reverse(rows)}
      _other -> {:error, :invalid_result}
    end
  end

  defp validation_opts(opts), do: Keyword.take(opts, [:validation])

  defp default_destination(database) do
    root = database |> Path.dirname() |> Path.dirname()
    timestamp = DateTime.utc_now() |> Calendar.strftime("%Y%m%dT%H%M%SZ")

    Path.join([
      root,
      "backups",
      "jidoka-#{timestamp}-#{System.unique_integer([:positive])}.sqlite3"
    ])
  end

  defp database_set(database), do: [database, database <> "-wal", database <> "-shm"]

  defp file_digest(path) do
    digest =
      path
      |> File.stream!(1_048_576, [])
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()

    Base.encode16(digest, case: :lower)
  end
end
