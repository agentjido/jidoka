defmodule Jidoka.Storage do
  use Boundary,
    deps: [Jidoka.{Repo, Vault}],
    exports: [Resource]

  @moduledoc """
  Provides the stable API for Jidoka durable storage.

  Storage implementation modules stay private to this boundary. Other Jidoka
  boundaries use this module instead of a database, checkpoint, filesystem, or
  object-store implementation.
  """

  alias Jidoka.Storage.{
    Checkpoints,
    Credentials,
    Database,
    Filesystems,
    ObjectStore,
    S3,
    TurnHistory
  }

  @type health :: %{
          enabled: boolean(),
          bucket: String.t(),
          encryption: :aes256 | :aws_kms | :none
        }

  @doc false
  defdelegate history_children(), to: TurnHistory, as: :children

  @doc false
  defdelegate save_turn_history(turn, entries), to: TurnHistory, as: :save

  @doc false
  defdelegate search_turn_history(scope, options), to: TurnHistory, as: :search

  @doc false
  defdelegate read_turn_history(scope, options), to: TurnHistory, as: :read

  @doc false
  defdelegate prepare_turn_history(requeue), to: TurnHistory, as: :prepare

  @doc false
  defdelegate turn_history_files(database), to: TurnHistory, as: :files

  @doc "Returns the storage target compiled into this artifact."
  @spec target() :: :desktop | :server
  defdelegate target(), to: Database

  @doc "Checks object-storage availability without changing it."
  @spec health() :: {:ok, health()} | {:error, term()}
  def health, do: S3.health()

  @doc "Reports whether object storage is enabled in this installation."
  defdelegate object_storage_enabled?(), to: S3, as: :enabled?

  @doc "Reports non-secret object storage configuration."
  defdelegate object_storage_configuration(), to: S3, as: :configuration

  @doc false
  @spec config_target() :: map()
  def config_target, do: Database.config_target()

  @doc false
  @spec data_layer() :: module()
  def data_layer, do: Database.data_layer()

  @doc false
  @spec repo() :: module()
  def repo, do: Database.repo()

  @doc false
  defdelegate shared_repo?(repo), to: Database

  @doc false
  @spec migration_path() :: String.t()
  def migration_path, do: Database.migration_path()

  @doc "Compares the selected database schema with migration files without creating a table."
  def migration_status do
    {:ok, migrations(repo(), migration_path())}
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :migration_read_failed}
  end

  @doc false
  defdelegate migrations(repo, path), to: Database

  @doc false
  defdelegate postgres_migration_source(repo), to: Database

  @doc "Counts checkpoint rows and stored bytes without loading checkpoint data."
  defdelegate checkpoint_usage(), to: Checkpoints, as: :usage

  @doc false
  @spec snapshot_path() :: String.t()
  def snapshot_path, do: Database.snapshot_path()

  @doc false
  @spec database_path() :: Path.t()
  def database_path, do: Database.path()

  @doc false
  @spec checkpoint_adapter() :: {module(), keyword()}
  def checkpoint_adapter, do: Checkpoints.adapter()

  @doc false
  @spec compare_and_swap_checkpoints(Jido.Persistence.Store.config(), [
          {binary(), Jido.Persistence.Store.condition(), binary()}
        ]) :: :ok | {:error, term()}
  defdelegate compare_and_swap_checkpoints(store, writes),
    to: Checkpoints,
    as: :compare_and_swap_all

  @doc false
  @spec checkpoint_records() :: {:ok, [map()]} | {:error, term()}
  def checkpoint_records, do: Checkpoints.records()

  @doc false
  defdelegate checkpoint_page(prefix, cursor, limit), to: Checkpoints, as: :page

  @doc false
  @spec sync_object_credentials(keyword()) :: :ok | {:error, term()}
  def sync_object_credentials(opts \\ []), do: Credentials.sync(opts)

  @doc false
  @spec ensure_object_storage(keyword()) :: :ok | {:error, term()}
  def ensure_object_storage(opts \\ Application.get_env(:jidoka, S3, [])),
    do: S3.ensure_ready(opts)

  @doc false
  @spec workspace_options() :: {:ok, keyword()} | {:error, term()}
  def workspace_options, do: Filesystems.workspace_options()

  @doc false
  defdelegate object_digest(bytes), to: ObjectStore, as: :digest

  @doc false
  def put_object(bytes) do
    with {:ok, _ref} <- ObjectStore.put(bytes), do: :ok
  end

  @doc false
  defdelegate get_object(digest, size), to: ObjectStore, as: :get_by_digest
end
