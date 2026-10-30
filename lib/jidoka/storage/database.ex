defmodule Jidoka.Storage.Database do
  @moduledoc "Compile-selected SQL database configuration."

  @storage Application.compile_env!(:jidoka, :storage)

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
