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

  def target, do: @storage.target

  @spec config_target() :: map()
  def config_target, do: @storage

  @spec data_layer() :: module()
  def data_layer, do: @storage.data_layer

  @spec repo() :: module()
  def repo, do: @storage.repo

  @spec migration_path() :: String.t()
  def migration_path, do: Application.app_dir(:jidoka, @storage.migration_path)

  @spec snapshot_path() :: String.t()
  def snapshot_path, do: Application.app_dir(:jidoka, @storage.snapshot_path)

  @spec path() :: Path.t()
  def path do
    :jidoka
    |> Application.fetch_env!(@storage.repo)
    |> Keyword.fetch!(:database)
  end
end
