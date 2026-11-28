defmodule Jidoka.Storage.Database do
  @moduledoc false

  @postgres %{
    target: :server,
    data_layer: AshPostgres.DataLayer,
    repo: Jidoka.Repo.Postgres,
    migration_path: "priv/repo/postgres/migrations",
    snapshot_path: "priv/repo/postgres/resource_snapshots",
    release: :jidoka_server
  }

  @storage Application.compile_env(:jidoka, :storage, @postgres)

  @doc "Returns the compiled storage target."
  def target, do: @storage.target

  @doc "Returns the compiled storage target configuration."
  @spec config_target() :: map()
  def config_target, do: @storage

  @doc "Returns the compiled Ash data layer."
  @spec data_layer() :: module()
  def data_layer, do: @storage.data_layer

  @doc "Returns the selected Ecto repository module."
  @spec repo() :: module()
  def repo, do: @storage.repo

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
