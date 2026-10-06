defmodule Jidoka.Data.Migrator do
  @moduledoc """
  Runs the one packaged migration set through a release-safe boundary.

  Server migration is explicit. Desktop migration holds the data-root lock and
  creates a validated backup before it changes an existing schema.
  """

  alias Jidoka.Data.{DesktopLock, SchemaCheck, SqliteBackup}

  defmodule Error do
    @moduledoc false
    defexception [:message, :reason]
  end

  @doc "Runs all pending migrations for the compiled storage target."
  @spec run(keyword()) :: {:ok, map()} | {:error, term()}
  def run(opts \\ []) when is_list(opts) do
    with :ok <- Jidoka.Data.Target.validate_runtime_target() do
      operation = fn -> run_locked(opts) end

      if desktop?() and Keyword.get(opts, :lock?, true),
        do:
          DesktopLock.with_lock(operation,
            root: Keyword.get(opts, :root, DesktopLock.data_root())
          ),
        else: operation.()
    end
  end

  @doc "Runs migrations and raises a redacted release error on failure."
  @spec run!(keyword()) :: map()
  def run!(opts \\ []) do
    case run(opts) do
      {:ok, result} -> result
      {:error, reason} -> raise Error, message: "Jidoka migration failed", reason: reason
    end
  end

  @doc "Runs the startup schema check with only the selected Repo started."
  @spec schema_check(keyword()) :: :ok | {:error, term()}
  def schema_check(opts \\ []) do
    repo = Keyword.get(opts, :repo, Jidoka.Data.repo())

    case Ecto.Migrator.with_repo(repo, fn _started_repo -> SchemaCheck.run() end) do
      {:ok, result, _apps} -> result
      {:error, _reason} -> {:error, {:schema_check_failed, :repo_start}}
    end
  rescue
    _exception -> {:error, {:schema_check_failed, :repo_start}}
  end

  @doc false
  @spec migration_path() :: Path.t()
  def migration_path, do: Ecto.Migrator.migrations_path(Jidoka.Data.repo())

  defp run_locked(opts) do
    repo = Keyword.get(opts, :repo, Jidoka.Data.repo())

    case Ecto.Migrator.with_repo(repo, fn started_repo -> migrate(started_repo, opts) end) do
      {:ok, {:ok, result}, _apps} ->
        {:ok, result}

      {:ok, {:error, reason, nil}, _apps} ->
        {:error, reason}

      {:ok, {:error, reason, backup}, _apps} ->
        restore_after_failure(repo, backup, reason, opts)

      {:error, _reason} ->
        {:error, {:migration_failed, :repo_start}}
    end
  rescue
    _exception -> {:error, {:migration_failed, :runtime}}
  catch
    kind, _reason -> {:error, {:migration_failed, kind}}
  end

  defp migrate(repo, opts) do
    path = Keyword.get(opts, :migration_path, migration_path())
    migrations = Ecto.Migrator.migrations(repo, path)
    pending = pending_versions(migrations)

    case prepare_backup(repo, pending, opts) do
      {:ok, backup} -> migrate_prepared(repo, path, pending, backup, opts)
      {:error, reason} -> {:error, reason, nil}
    end
  rescue
    _exception -> {:error, {:migration_failed, :execution}, nil}
  catch
    kind, _reason -> {:error, {:migration_failed, kind}, nil}
  end

  defp migrate_prepared(repo, path, pending, backup, opts) do
    with {:ok, migrated} <- run_migrations(repo, path, opts),
         :ok <- SchemaCheck.run() do
      {:ok,
       %{
         target: Jidoka.Data.target(),
         pending_versions: pending,
         migrated_versions: migrated,
         backup: backup
       }}
    else
      {:error, reason} -> {:error, reason, backup}
    end
  rescue
    _exception -> {:error, {:migration_failed, :execution}, backup}
  catch
    kind, _reason -> {:error, {:migration_failed, kind}, backup}
  end

  defp prepare_backup(_repo, [], _opts), do: {:ok, nil}

  defp prepare_backup(repo, _pending, opts) do
    if desktop?() and existing_desktop_schema?(repo) do
      backup_opts =
        [repo: repo, database: Keyword.get(opts, :database, DesktopLock.database_path())]
        |> maybe_put(:destination, Keyword.get(opts, :backup_destination))
        |> maybe_put(:available_bytes, Keyword.get(opts, :available_bytes))

      case SqliteBackup.create(backup_opts) do
        {:ok, backup} ->
          {:ok, backup}

        {:error, reason} ->
          {:error, {:backup_failed, reason}}
      end
    else
      {:ok, nil}
    end
  end

  defp run_migrations(repo, path, opts) do
    runner = Keyword.get(opts, :runner, &Ecto.Migrator.run(&1, &2, :up, all: true))

    case runner.(repo, path) do
      versions when is_list(versions) -> {:ok, versions}
      {:error, _reason} = error -> error
      other -> {:error, {:invalid_migration_result, other}}
    end
  end

  defp existing_desktop_schema?(repo) do
    case Ecto.Adapters.SQL.query(
           repo,
           "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'jidoka_agents'",
           []
         ) do
      {:ok, %{rows: [[1]]}} -> true
      _other -> false
    end
  end

  defp restore_after_failure(repo, backup, reason, opts) do
    restore_opts = [
      repo: repo,
      lock?: false,
      database: Keyword.get(opts, :database, DesktopLock.database_path()),
      root: Keyword.get(opts, :root, DesktopLock.data_root())
    ]

    case SqliteBackup.restore(backup.path, restore_opts) do
      {:ok, _manifest} ->
        {:error, {:migration_failed_and_restored, reason, backup.sha256}}

      {:error, restore_reason} ->
        {:error, {:migration_and_restore_failed, reason, restore_reason}}
    end
  end

  defp pending_versions(migrations) do
    migrations
    |> Enum.flat_map(fn
      {:down, version, _name} -> [version]
      _migration -> []
    end)
    |> Enum.sort()
  end

  defp desktop? do
    Application.fetch_env!(:jidoka, :storage).target == :desktop
  end

  defp maybe_put(options, _key, nil), do: options
  defp maybe_put(options, key, value), do: Keyword.put(options, key, value)
end
