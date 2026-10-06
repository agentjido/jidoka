defmodule Jidoka.Storage do
  @moduledoc "Compile-selected storage configuration and Jido persistence domain."

  use Ash.Domain

  resources do
    resource Jidoka.Storage.JidoStore
  end

  @storage Application.compile_env!(:jidoka, :storage)
  @target_string Atom.to_string(@storage.target)
  @persistence {AshJido.Persistence.Adapter, resource: Jidoka.Storage.JidoStore}

  @spec config_target() :: map()
  def config_target, do: @storage

  @spec target() :: :desktop | :server
  def target, do: @storage.target

  @spec data_layer() :: module()
  def data_layer, do: @storage.data_layer

  @spec repo() :: module()
  def repo, do: @storage.repo

  @spec migration_path() :: String.t()
  def migration_path, do: Application.app_dir(:jidoka, @storage.migration_path)

  @spec snapshot_path() :: String.t()
  def snapshot_path, do: Application.app_dir(:jidoka, @storage.snapshot_path)

  @spec release() :: atom()
  def release, do: @storage.release

  @spec persistence() :: {module(), keyword()}
  def persistence, do: @persistence

  @spec validate_runtime_target(String.t() | nil) :: :ok | no_return()
  def validate_runtime_target(runtime_target \\ System.get_env("JIDOKA_TARGET"))

  def validate_runtime_target(nil), do: :ok

  def validate_runtime_target(@target_string), do: :ok

  def validate_runtime_target(runtime_target) do
    raise ArgumentError,
          "JIDOKA_TARGET=#{inspect(runtime_target)} does not match compiled target #{@storage.target}"
  end

  @spec database_path() :: Path.t()
  def database_path do
    :jidoka
    |> Application.fetch_env!(@storage.repo)
    |> Keyword.fetch!(:database)
  end

  @doc false
  @spec checkpoint_records() :: {:ok, [map()]} | {:error, term()}
  def checkpoint_records do
    Jidoka.Storage.JidoStore
    |> Ash.read(
      action: :ash_jido_persistence_read,
      domain: __MODULE__,
      authorize?: false
    )
    |> case do
      {:ok, records} ->
        records =
          records
          |> Enum.map(&Map.take(&1, [:key, :value, :write_token]))
          |> Enum.sort_by(& &1.key)

        {:ok, records}

      {:error, error} ->
        {:error, error}
    end
  end
end
