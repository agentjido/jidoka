defmodule Jidoka.StorageTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Ash.Domain.Info, as: DomainInfo
  alias AshJido.Persistence.StoreInfo
  alias Jidoka.Agents.Revision
  alias Jidoka.Storage.Checkpoints.{Domain, Record}

  test "one compile target selects one data layer and Repo" do
    storage = Jidoka.Storage.config_target()

    assert storage.target in [:desktop, :server]
    assert Jidoka.Storage.target() == storage.target
    assert Jidoka.Storage.data_layer() == storage.data_layer
    assert Jidoka.Storage.repo() == storage.repo
    assert String.ends_with?(Jidoka.Storage.migration_path(), storage.migration_path)
    assert String.ends_with?(Jidoka.Storage.snapshot_path(), storage.snapshot_path)
    assert Application.fetch_env!(:jidoka, :ecto_repos) == [storage.repo]
    assert Ash.DataLayer.data_layer(Revision) == storage.data_layer
  end

  test "the Resource, application, Jido, and migration path use the selected Repo" do
    repo = Jidoka.Storage.repo()

    assert repo in Jidoka.Supervisor.children()

    assert %Jido.Persistence.Config{store: {AshJido.Persistence.Adapter, resource: Record}} =
             Jidoka.Jido.__jido_persistence__()

    assert :ok = StoreInfo.validate(Record)
    assert DomainInfo.resources(Domain) == [Record]
    assert Jidoka.Storage.migration_path() == Ecto.Migrator.migrations_path(repo)

    assert resource_repo(Revision, Jidoka.Storage.data_layer()) == repo
    assert resource_repo(Record, Jidoka.Storage.data_layer()) == repo
  end

  test "runtime configuration cannot select a different store" do
    assert Jidoka.Storage.repo() == Jidoka.Storage.config_target().repo
    assert Jidoka.Storage.target() == Jidoka.Storage.config_target().target
    assert Jidoka.Storage.checkpoint_adapter() == Jidoka.Jido.__jido_persistence__().store
    assert {:ok, %{enabled: false}} = Jidoka.Storage.health()
  end

  test "reads the migration ledger without creating it and translates a storage failure" do
    repo = Jidoka.Storage.repo()
    path = Jidoka.Storage.migration_path()
    ledger = [{:up, 1, "complete"}, {:down, 2, "pending"}]

    expect(Ecto.Migrator, :migrations, fn ^repo, ^path, [skip_table_creation: true] -> ledger end)
    assert Jidoka.Storage.migration_status() == {:ok, ledger}

    expect(Ecto.Migrator, :migrations, fn ^repo, ^path, [skip_table_creation: true] ->
      raise DBConnection.ConnectionError, "internal details"
    end)

    assert Jidoka.Storage.migration_status() == {:error, :migration_read_failed}
    assert :ok = Jidoka.Storage.ensure_object_storage(enabled: false)
  end

  defp resource_repo(resource, data_layer) do
    info = Module.concat(data_layer, Info)
    info.repo(resource)
  end
end
