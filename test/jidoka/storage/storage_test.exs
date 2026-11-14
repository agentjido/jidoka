defmodule Jidoka.StorageTest do
  use ExUnit.Case, async: true

  alias Jidoka.Agents.{Agent, AgentEvent}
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
    assert Ash.DataLayer.data_layer(Agent) == storage.data_layer
    assert Ash.DataLayer.data_layer(AgentEvent) == storage.data_layer
  end

  test "the Resource, application, Jido, and migration path use the selected Repo" do
    repo = Jidoka.Storage.repo()

    assert repo in Jidoka.Application.children()

    assert %Jido.Persistence.Config{store: {AshJido.Persistence.Adapter, resource: Record}} =
             Jidoka.Jido.__jido_persistence__()

    assert :ok = AshJido.Persistence.StoreInfo.validate(Record)
    assert Ash.Domain.Info.resources(Domain) == [Record]
    assert Jidoka.Storage.migration_path() == Ecto.Migrator.migrations_path(repo)

    assert resource_repo(Agent, Jidoka.Storage.data_layer()) == repo
    assert resource_repo(AgentEvent, Jidoka.Storage.data_layer()) == repo
    assert resource_repo(Record, Jidoka.Storage.data_layer()) == repo
  end

  test "runtime configuration cannot select a different store" do
    assert Jidoka.Storage.repo() == Jidoka.Storage.config_target().repo
    assert Jidoka.Storage.target() == Jidoka.Storage.config_target().target
    assert Jidoka.Storage.checkpoint_adapter() == Jidoka.Jido.__jido_persistence__().store
    assert {:ok, %{enabled: false}} = Jidoka.Storage.health()
  end

  defp resource_repo(resource, data_layer) do
    data_layer
    |> Module.concat(Info)
    |> apply(:repo, [resource])
  end
end
