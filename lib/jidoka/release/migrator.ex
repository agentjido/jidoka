defmodule Jidoka.Release.Migrator do
  @moduledoc """
  Runs the one packaged migration set through a release-safe boundary.

  Server migration is explicit. Desktop migration creates a validated backup
  before it changes an existing schema.
  """

  alias Ecto.Adapters.SQL
  alias Jidoka.Release.{Backup, Schema}

  @desktop? Application.compile_env(:jidoka, [:storage, :target], :server) == :desktop

  @agent_query "SELECT agent_id, version, document, inference_connection_id, restored_from, inserted_at FROM jidoka_agent_revision WHERE 1 = 0"
  @required_queries [
    @agent_query,
    "SELECT agent_id, definition_id, definition_version, binding_digest, work_state, turn_id, waiting, last_outcome, session_id FROM jidoka_runtime_work WHERE 1 = 0",
    "SELECT jti, subject, expires_at, purpose, extra_data, created_at, updated_at FROM jidoka_auth_tokens WHERE 1 = 0",
    "SELECT id, name, model, encrypted_api_key, inserted_at, updated_at FROM jidoka_inference_connections WHERE 1 = 0",
    "SELECT provider, encrypted_api_key, inserted_at, updated_at FROM jidoka_provider_credentials WHERE 1 = 0",
    "SELECT name, encrypted_access_key_id, encrypted_secret_access_key, encrypted_session_token, inserted_at, updated_at FROM jidoka_storage_credentials WHERE 1 = 0",
    "SELECT id, scope_type, scope_id, key, value, schema_version, updated_by, inserted_at, updated_at FROM jidoka_settings WHERE 1 = 0",
    "SELECT id, node_owner, email, name, hashed_password, inserted_at, updated_at FROM jidoka_users WHERE 1 = 0",
    "SELECT key, value, write_token FROM jido_persistence_records WHERE 1 = 0"
  ]
  @legacy_agent_query if(@desktop?,
                        do: "SELECT id FROM jidoka_agents WHERE 1 = 0",
                        else: "SELECT to_regclass('jidoka_agents') IS NOT NULL"
                      )

  defmodule Error do
    @moduledoc false
    defexception [:message, :reason]
  end

  @doc "Runs all pending migrations for the compiled storage target."
  @spec run(keyword()) :: {:ok, map()} | {:error, term()}
  def run(opts \\ []) when is_list(opts) do
    if Jidoka.Storage.shared_repo?(Keyword.get(opts, :repo, Jidoka.Storage.repo())) do
      {:error, {:migration_failed, :use_host_migrations}}
    else
      run_migration(opts)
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

  @doc "Checks the schema, and starts only the selected Repo when needed."
  @spec schema_check(keyword()) :: :ok | {:error, term()}
  def schema_check(opts \\ []) do
    repo = Keyword.get(opts, :repo, Jidoka.Storage.repo())

    if Process.whereis(repo) do
      check_schema(opts)
    else
      check_with_repo(repo, opts)
    end
  rescue
    _exception -> {:error, {:schema_check_failed, :repo_start}}
  end

  defp check_with_repo(repo, opts) do
    case Ecto.Migrator.with_repo(repo, fn _started_repo -> check_schema(opts) end) do
      {:ok, result, _apps} -> result
      {:error, _reason} -> {:error, {:schema_check_failed, :repo_start}}
    end
  end

  @doc false
  @spec check_schema(keyword()) :: :ok | {:error, term()}
  def check_schema(opts \\ []) do
    repo = Keyword.get(opts, :repo, Jidoka.Storage.repo())
    path = Keyword.get(opts, :migration_path, migration_path())

    migrations =
      Keyword.get(opts, :migrations, fn -> Jidoka.Storage.migrations(repo, path) end)

    query = Keyword.get(opts, :query, &SQL.query/3)

    with :ok <- check_migrations(migrations.()),
         :ok <- check_queries(repo, query),
         :ok <- reject_legacy_agent_schema(repo, query),
         :ok <- Schema.check(repo, query, Jidoka.Storage.target()) do
      check_integrity(repo, query)
    end
  rescue
    _exception -> {:error, {:schema_check_failed, :unavailable}}
  end

  @doc false
  @spec migration_path() :: Path.t()
  def migration_path, do: Jidoka.Storage.migration_path()

  defp run_migration(opts) do
    repo = Keyword.get(opts, :repo, Jidoka.Storage.repo())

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

    with :ok <- reject_legacy_migration_schema(repo),
         {:ok, backup} <- prepare_backup(repo, pending, opts) do
      migrate_prepared(repo, path, pending, backup, opts)
    else
      {:error, reason} -> {:error, reason, nil}
    end
  rescue
    _exception -> {:error, {:migration_failed, :execution}, nil}
  catch
    kind, _reason -> {:error, {:migration_failed, kind}, nil}
  end

  defp migrate_prepared(repo, path, pending, backup, opts) do
    schema_check =
      Keyword.get(opts, :schema_check, fn ->
        check_schema(repo: repo, migration_path: path)
      end)

    with {:ok, migrated} <- run_migrations(repo, path, opts),
         :ok <- schema_check.() do
      {:ok,
       %{
         target: Jidoka.Storage.target(),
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

  if @desktop? do
    defp prepare_backup(_repo, [], _opts), do: {:ok, nil}

    defp prepare_backup(repo, _pending, opts) do
      if existing_desktop_schema?(repo) do
        backup_opts =
          [
            repo: repo,
            database: Keyword.get(opts, :database, Jidoka.Storage.database_path()),
            validation: :migration_source
          ]
          |> maybe_put(:destination, Keyword.get(opts, :backup_destination))
          |> maybe_put(:available_bytes, Keyword.get(opts, :available_bytes))

        case Backup.create(backup_opts) do
          {:ok, backup} -> {:ok, backup}
          {:error, reason} -> {:error, {:backup_failed, reason}}
        end
      else
        {:ok, nil}
      end
    end

    defp existing_desktop_schema?(repo) do
      case SQL.query(
             repo,
             "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'jidoka_users'",
             []
           ) do
        {:ok, %{rows: [[1]]}} -> true
        _other -> false
      end
    end

    defp maybe_put(options, _key, nil), do: options
    defp maybe_put(options, key, value), do: Keyword.put(options, key, value)
  else
    defp prepare_backup(_repo, _pending, _opts), do: {:ok, nil}
  end

  defp run_migrations(repo, path, opts) do
    runner = Keyword.get(opts, :runner, &run_target_migrations/2)

    case runner.(repo, path) do
      versions when is_list(versions) -> {:ok, versions}
      {:error, _reason} = error -> error
      other -> {:error, {:invalid_migration_result, other}}
    end
  end

  if @desktop? do
    defp run_target_migrations(repo, path) do
      Ecto.Migrator.run(repo, path, :up, all: true)
    end

    defp reject_legacy_migration_schema(repo) do
      reject_legacy_agent_schema(repo, &SQL.query/3)
    end
  else
    defp run_target_migrations(repo, path) do
      Jidoka.Migrator.migrate_postgres(repo, path, :up, Jidoka.Migrator.current_version())
    end

    defp reject_legacy_migration_schema(repo) do
      if Jidoka.Migrator.legacy_postgres_schema?(repo),
        do: {:error, {:schema_check_failed, :reset_required}},
        else: :ok
    end
  end

  defp restore_after_failure(repo, backup, reason, opts) do
    restore_opts = [
      repo: repo,
      database: Keyword.get(opts, :database, Jidoka.Storage.database_path()),
      data_root: Keyword.get(opts, :root),
      validation: :migration_source
    ]

    case Backup.restore(backup.path, restore_opts) do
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

  defp check_migrations([]), do: {:error, {:schema_check_failed, :missing_migrations}}

  defp check_migrations(migrations) when is_list(migrations) do
    pending = for {status, version, _name} <- migrations, status != :up, do: version

    if pending == [],
      do: :ok,
      else: {:error, {:schema_check_failed, {:pending_migrations, Enum.sort(pending)}}}
  end

  defp check_migrations(_migrations), do: {:error, {:schema_check_failed, :migrations}}

  defp check_queries(repo, query) do
    Enum.reduce_while(@required_queries, :ok, fn statement, :ok ->
      case query.(repo, statement, []) do
        {:ok, _result} ->
          {:cont, :ok}

        {:error, _reason} when statement == @agent_query ->
          {:halt, missing_agent_schema(repo, query)}

        {:error, _reason} ->
          {:halt, {:error, {:schema_check_failed, :required_tables}}}
      end
    end)
  end

  defp reject_legacy_agent_schema(repo, query) do
    case query.(repo, @legacy_agent_query, []) do
      {:ok, %{rows: [[false]]}} -> :ok
      {:ok, _result} -> {:error, {:schema_check_failed, :reset_required}}
      {:error, _reason} -> :ok
    end
  end

  defp missing_agent_schema(repo, query) do
    case reject_legacy_agent_schema(repo, query) do
      :ok -> {:error, {:schema_check_failed, :required_tables}}
      error -> error
    end
  end

  if @desktop? do
    defp check_integrity(repo, query) do
      case query.(repo, "PRAGMA quick_check", []) do
        {:ok, %{rows: [["ok"]]}} -> :ok
        _result -> {:error, {:schema_check_failed, :integrity}}
      end
    end
  else
    defp check_integrity(_repo, _query), do: :ok
  end
end
