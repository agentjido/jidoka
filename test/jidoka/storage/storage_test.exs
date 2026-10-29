defmodule Jidoka.StorageTest do
  use ExUnit.Case, async: true

  alias Jidoka.Actors.{Actor, ActorEvent}
  alias Jidoka.Storage
  alias Jidoka.Storage.Domain
  alias Jidoka.Storage.JidoStore

  test "one compile target selects one data layer and Repo" do
    storage = Storage.config_target()

    assert storage.target in [:desktop, :server]
    assert Storage.target() == storage.target
    assert Storage.data_layer() == storage.data_layer
    assert Storage.repo() == storage.repo
    assert String.ends_with?(Storage.migration_path(), storage.migration_path)
    assert String.ends_with?(Storage.snapshot_path(), storage.snapshot_path)
    assert Application.fetch_env!(:jidoka, :ecto_repos) == [storage.repo]
    assert Ash.DataLayer.data_layer(Actor) == storage.data_layer
    assert Ash.DataLayer.data_layer(ActorEvent) == storage.data_layer
  end

  test "the Resource, application, Jido, and migration path use the selected Repo" do
    repo = Storage.repo()

    assert repo in Jidoka.Application.children()

    assert {AshJido.Persistence.Adapter, resource: JidoStore} =
             Jidoka.Jido.__jido_persistence__()

    assert :ok = AshJido.Persistence.StoreInfo.validate(JidoStore)
    assert Ash.Domain.Info.resources(Domain) == [JidoStore]
    assert Storage.migration_path() == Ecto.Migrator.migrations_path(repo)

    assert resource_repo(Actor, Storage.data_layer()) == repo
    assert resource_repo(ActorEvent, Storage.data_layer()) == repo
    assert resource_repo(JidoStore, Storage.data_layer()) == repo
  end

  test "runtime configuration cannot select a different store" do
    assert Storage.repo() == Storage.config_target().repo
    assert Storage.target() == Storage.config_target().target
  end

  defp resource_repo(resource, data_layer) do
    data_layer
    |> Module.concat(Info)
    |> apply(:repo, [resource])
  end
end
