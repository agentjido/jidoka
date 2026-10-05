defmodule Jidoka.AgentLoaderTest do
  use Jidoka.DataCase, async: false

  alias Jido.Topology.Runtime
  alias Jidoka.{AgentLoader, AgentSpec, AgentView, Repo}

  test "loads enabled specifications with explicit initial state and activation policy" do
    topology_id = "loader-test/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}

    insert_spec("alice", "Alice", :eager, %{"label" => "Alice", "greetings" => 4})
    insert_spec("bob", "Bob", :lazy, %{"label" => "Bob", "greetings" => 2})

    start_supervised!(child)

    assert :ignore = AgentLoader.start(jido: Jidoka.Jido, topology_id: topology_id)

    assert %{agents: 2, active_members: 1, dormant_members: 1} =
             Runtime.status(Jidoka.Jido, topology_id)

    alice = Runtime.whereis_member(Jidoka.Jido, topology_id, "alice")
    assert is_pid(alice)
    assert Jido.AgentServer.agent(alice).state.greetings == 4
    refute Runtime.whereis_member(Jidoka.Jido, topology_id, "bob")

    stop_supervised!({Runtime, topology_id})
    start_supervised!(child)

    assert :ignore = AgentLoader.start(jido: Jidoka.Jido, topology_id: topology_id)

    assert %{agents: 2, active_members: 1, dormant_members: 1} =
             Runtime.status(Jidoka.Jido, topology_id)

    assert Runtime.whereis_member(Jidoka.Jido, topology_id, "alice")
    refute Runtime.whereis_member(Jidoka.Jido, topology_id, "bob")
  end

  test "rejects a persisted topology member without an enabled specification" do
    topology_id = "loader-drift-test/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}

    {:ok, request} =
      "orphan"
      |> AgentView.greeter_request("Orphan")
      |> Jidoka.AgentDefinition.new()

    start_supervised!(child)

    assert :ok =
             Runtime.add_agent(
               Jidoka.Jido,
               topology_id,
               request.id,
               request.definition,
               initial_state: request.initial_state
             )

    assert :ok = Runtime.await_ready(Jidoka.Jido, topology_id)

    assert {:error, {:topology_members_without_specs, ["orphan"]}} =
             AgentLoader.load(jido: Jidoka.Jido, topology_id: topology_id)
  end

  defp insert_spec(id, name, activation, initial_state) do
    request =
      id
      |> AgentView.greeter_request(name)
      |> Map.put("initial_state", initial_state)

    request
    |> AgentSpec.create_changeset(activation: activation)
    |> Repo.insert!()
  end
end
