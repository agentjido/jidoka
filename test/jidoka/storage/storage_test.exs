defmodule Jidoka.StorageTest do
  use ExUnit.Case, async: true

  alias Jidoka.Agents.{Agent, AgentEvent}
  alias Jidoka.Storage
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
    assert Ash.DataLayer.data_layer(Agent) == storage.data_layer
    assert Ash.DataLayer.data_layer(AgentEvent) == storage.data_layer
  end

  test "the Resource, application, Jido, and migration path use the selected Repo" do
    repo = Storage.repo()

    assert repo in Jidoka.Application.children()

    assert {AshJido.Persistence.Adapter, resource: JidoStore} =
             Jidoka.Jido.__jido_persistence__()

    assert :ok = AshJido.Persistence.StoreInfo.validate(JidoStore)
    assert Ash.Domain.Info.resources(Storage) == [JidoStore]
    assert Storage.migration_path() == Ecto.Migrator.migrations_path(repo)

    assert resource_repo(Agent, Storage.data_layer()) == repo
    assert resource_repo(AgentEvent, Storage.data_layer()) == repo
    assert resource_repo(JidoStore, Storage.data_layer()) == repo
  end

  test "runtime target validation cannot select a different store" do
    assert :ok = Storage.validate_runtime_target(Atom.to_string(Storage.target()))
    assert :ok = Storage.validate_runtime_target(nil)

    wrong_target = Map.fetch!(%{server: "desktop", desktop: "server"}, Storage.target())

    assert_raise ArgumentError, ~r/does not match compiled target/, fn ->
      Storage.validate_runtime_target(wrong_target)
    end

    assert Storage.repo() == Storage.config_target().repo
  end

  defp resource_repo(resource, data_layer) do
    data_layer
    |> Module.concat(Info)
    |> apply(:repo, [resource])
  end
end
