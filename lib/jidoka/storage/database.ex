defmodule Jidoka.Storage.Database do
  @moduledoc false

  alias Jidoka.Repo.Postgres

  @postgres %{
    target: :server,
    data_layer: AshPostgres.DataLayer,
    repo: Postgres,
    migration_path: "priv/repo/postgres/migrations",
    snapshot_path: "priv/repo/postgres/resource_snapshots",
    release: :jidoka_server
  }

  @storage Application.compile_env(:jidoka, :storage, @postgres)

  @doc "Returns the compiled storage target."
  def target, do: @storage.target

  @doc "Returns the compiled storage target configuration."
  @spec config_target() :: map()
  def config_target, do: %{@storage | repo: repo()}

  @doc "Returns the compiled Ash data layer."
  @spec data_layer() :: module()
  def data_layer, do: @storage.data_layer

  @doc "Returns the selected Ecto repository module."
  @spec repo() :: module()
  if @storage.target == :server do
    def repo, do: Postgres.configured_repo()
  else
    def repo, do: @storage.repo
  end

  def shared_repo?(candidate), do: candidate == repo() and candidate != @storage.repo

  def postgres_migration_source(repo) do
    if shared_repo?(repo) do
      "jidoka_schema_migrations"
    else
      Keyword.get(repo.config(), :migration_source, "schema_migrations")
    end
  end

  def migrations(repo, path) do
    if shared_repo?(repo) do
      host_migrations(repo, path)
    else
      Ecto.Migrator.migrations(repo, path, skip_table_creation: true)
    end
  end

  defp host_migrations(repo, path) do
    import Ecto.Query, only: [from: 2]
    history = postgres_migration_source(repo)
    applied = MapSet.new(repo.all(from m in history, select: m.version))

    for file <- Path.wildcard(Path.join(path, "[0-9]*_*.exs")) do
      {id, "_" <> name} = file |> Path.basename(".exs") |> Integer.parse()
      {if(MapSet.member?(applied, id), do: :up, else: :down), id, name}
    end
  end

  @doc "Returns the absolute path to the selected migration set."
  @spec migration_path() :: String.t()
  def migration_path, do: Application.app_dir(:jidoka, @storage.migration_path)

  @doc "Returns the absolute path to the selected resource snapshots."
  @spec snapshot_path() :: String.t()
  def snapshot_path, do: Application.app_dir(:jidoka, @storage.snapshot_path)

  @doc "Returns the database path from the selected repository configuration."
  @spec path() :: Path.t()
  def path do
    :jidoka
    |> Application.fetch_env!(@storage.repo)
    |> Keyword.fetch!(:database)
  end
end
