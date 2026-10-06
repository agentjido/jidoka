defmodule Jidoka.Data do
  @moduledoc "Compile-selected storage configuration for one Jidoka artifact."

  @storage Application.compile_env!(:jidoka, :storage)

  @spec config_target() :: map()
  def config_target, do: @storage

  @spec target() :: :desktop | :server
  def target, do: @storage.target

  @spec data_layer() :: module()
  def data_layer, do: @storage.data_layer

  @spec repo() :: module()
  def repo, do: @storage.repo

  @spec migration_path() :: String.t()
  def migration_path, do: @storage.migration_path

  @spec snapshot_path() :: String.t()
  def snapshot_path, do: @storage.snapshot_path

  @spec release() :: atom()
  def release, do: @storage.release
end
