defmodule Jidoka.StorageTest do
  use ExUnit.Case, async: true

  alias Jidoka.Agents.{Agent, AgentEvent}
  alias Jidoka.Storage.{Checkpoints, Database, Profile}
  alias Jidoka.Storage.Checkpoints.{Domain, Record}

  test "one compile target selects one data layer and Repo" do
    storage = Database.config_target()

    assert storage.target in [:desktop, :server]
    assert Profile.target() == storage.target
    assert Database.data_layer() == storage.data_layer
    assert Database.repo() == storage.repo
    assert String.ends_with?(Database.migration_path(), storage.migration_path)
    assert String.ends_with?(Database.snapshot_path(), storage.snapshot_path)
    assert Application.fetch_env!(:jidoka, :ecto_repos) == [storage.repo]
    assert Ash.DataLayer.data_layer(Agent) == storage.data_layer
    assert Ash.DataLayer.data_layer(AgentEvent) == storage.data_layer
  end

  test "the Resource, application, Jido, and migration path use the selected Repo" do
    repo = Database.repo()

    assert repo in Jidoka.Application.children()

    assert {AshJido.Persistence.Adapter, resource: Record} =
             Jidoka.Jido.__jido_persistence__()

    assert :ok = AshJido.Persistence.StoreInfo.validate(Record)
    assert Ash.Domain.Info.resources(Domain) == [Record]
    assert Database.migration_path() == Ecto.Migrator.migrations_path(repo)

    assert resource_repo(Agent, Database.data_layer()) == repo
    assert resource_repo(AgentEvent, Database.data_layer()) == repo
    assert resource_repo(Record, Database.data_layer()) == repo
  end

  test "runtime configuration cannot select a different store" do
    assert Database.repo() == Database.config_target().repo
    assert Profile.target() == Database.config_target().target
    assert Checkpoints.adapter() == Jidoka.Jido.__jido_persistence__()

    assert %Profile{
             database: Database,
             checkpoints: Checkpoints,
             object_store: Jidoka.Storage.ObjectStore,
             filesystems: Jidoka.Storage.Filesystems,
             s3: Jidoka.Storage.S3
           } = Jidoka.Storage.profile()
  end

  defp resource_repo(resource, data_layer) do
    data_layer
    |> Module.concat(Info)
    |> apply(:repo, [resource])
  end
end
