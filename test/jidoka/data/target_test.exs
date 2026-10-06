defmodule Jidoka.Data.TargetTest do
  use ExUnit.Case, async: true

  alias Jidoka.Agents.{Agent, AgentEvent}
  alias Jidoka.Data
  alias Jidoka.Data.Target

  test "one compile target selects one data layer and Repo" do
    storage = Data.config_target()

    assert storage.target in [:desktop, :server]
    assert Data.target() == storage.target
    assert Data.data_layer() == storage.data_layer
    assert Data.repo() == storage.repo
    assert Data.migration_path() == storage.migration_path
    assert Data.snapshot_path() == storage.snapshot_path
    assert Application.fetch_env!(:jidoka, :ecto_repos) == [storage.repo]
    assert Ash.DataLayer.data_layer(Agent) == storage.data_layer
    assert Ash.DataLayer.data_layer(AgentEvent) == storage.data_layer
  end

  test "the Resource, application, Jido, and migration path use the selected Repo" do
    repo = Data.repo()

    assert repo in Jidoka.Application.children()
    assert {Jido.Persistence.Ecto, repo: ^repo} = Jidoka.Jido.__jido_persistence__()
    assert Data.migration_path() == repo.migrations_path()

    assert resource_repo(Agent, Data.data_layer()) == repo
    assert resource_repo(AgentEvent, Data.data_layer()) == repo
  end

  test "runtime target validation cannot select a different store" do
    assert :ok = Target.validate_runtime_target(Atom.to_string(Data.target()))
    assert :ok = Target.validate_runtime_target(nil)

    wrong_target = Map.fetch!(%{server: "desktop", desktop: "server"}, Data.target())

    assert_raise ArgumentError, ~r/does not match compiled target/, fn ->
      Target.validate_runtime_target(wrong_target)
    end

    assert Data.repo() == Data.config_target().repo
  end

  defp resource_repo(resource, data_layer) do
    data_layer
    |> Module.concat(Info)
    |> apply(:repo, [resource])
  end
end
