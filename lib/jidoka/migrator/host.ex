defmodule Jidoka.Migrator.Host do
  @moduledoc false

  import Ecto.Migration, only: [direction: 0, execute: 1, flush: 0]

  alias Jidoka.{Migrator, Storage}

  # The outer host migration already holds Ecto's migration lock. Queue commands
  # on its runner so all versions and the host stamp commit or roll back together.
  @doc "Runs pinned Jidoka changes in the host migration transaction."
  @spec run(module(), :up | :down, pos_integer()) :: :ok
  def run(repo, direction, version) do
    check_host!(repo)

    if direction == :up do
      flush()

      if Migrator.legacy_postgres_schema?(repo) do
        raise Ecto.MigrationError, "the legacy Jidoka schema requires a separate database"
      end

      repo.query!("""
      CREATE TABLE IF NOT EXISTS jidoka_schema_migrations (
        version bigint PRIMARY KEY, inserted_at timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      """)
    end

    applied = applied(repo)

    for id <- pending(applied, direction, version) do
      module = load_migration!(id)
      apply(module, direction, [])
      execute(fn -> record(repo, direction, id) end)
    end

    if direction == :down and version == 1 and applied != [] do
      execute("DROP TABLE IF EXISTS jidoka_schema_migrations")
    end

    :ok
  end

  @doc "Reads the Jidoka version IDs without creating a table."
  @spec applied(module()) :: [pos_integer()]
  def applied(repo) do
    case repo.query!(
           "SELECT to_regclass(format('%I.jidoka_schema_migrations', current_schema())) IS NOT NULL"
         ).rows do
      [[true]] ->
        repo.query!("SELECT version FROM jidoka_schema_migrations ORDER BY version").rows
        |> List.flatten()

      [[false]] ->
        []
    end
  end

  @doc "Checks the applied sequence and returns the IDs in execution order."
  @spec pending([pos_integer()], :up | :down, pos_integer()) :: [pos_integer()]
  def pending(applied, direction, version) do
    ids = Migrator.versions()

    unless applied == Enum.take(ids, length(applied)) do
      raise Ecto.MigrationError,
            "Jidoka migration history is incomplete or newer than this package"
    end

    case direction do
      :up -> Enum.take(ids, version) -- applied
      :down -> applied |> Enum.drop(version - 1) |> Enum.reverse()
    end
  end

  defp check_host!(repo) do
    unless repo.in_transaction?() and Ecto.Migration.repo() == repo do
      raise Ecto.MigrationError, "run Jidoka in a transactional migration on #{inspect(repo)}"
    end

    unless Spark.implements_behaviour?(repo, AshPostgres.Repo) do
      raise Ecto.MigrationError, "the shared Repo must use AshPostgres.Repo"
    end

    if repo.config()[:migration_source] == Storage.postgres_migration_source(repo) do
      raise Ecto.MigrationError, "reserve jidoka_schema_migrations for Jidoka"
    end

    if Ecto.Migration.prefix() || repo.config()[:migration_default_prefix] do
      raise Ecto.MigrationError, "use the Repo search_path for Jidoka, without a migration prefix"
    end
  end

  defp load_migration!(id) do
    [path] = Path.wildcard(Path.join(Storage.migration_path(), "#{id}_*.exs"))
    [{module, _}] = Code.compile_file(path)
    module
  end

  defp record(repo, :up, id) do
    repo.query!("INSERT INTO jidoka_schema_migrations (version) VALUES ($1)", [id])
  end

  defp record(repo, :down, id) do
    repo.query!("DELETE FROM jidoka_schema_migrations WHERE version = $1", [id])
  end
end
