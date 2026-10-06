defmodule Jidoka.Agents.LoaderTest do
  use Jidoka.DataCase, async: false

  alias Jido.Topology.Runtime
  alias Jidoka.Agents.{Loader, Lowerer, Projection}
  alias JidokaTest.AgentDocuments

  test "loads saved definitions with explicit initial state and activation policy" do
    topology_id = "loader-test/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}

    insert_spec("alice", "Alice", "eager", %{"greetings" => 4})
    insert_spec("bob", "Bob", "lazy", %{"greetings" => 2})

    start_supervised!(child)

    assert :ignore = Loader.start(jido: Jidoka.Jido, topology_id: topology_id)

    assert %{agents: 2, active_members: 1, dormant_members: 1} =
             Runtime.status(Jidoka.Jido, topology_id)

    alice = Runtime.whereis_member(Jidoka.Jido, topology_id, "alice")
    assert is_pid(alice)
    assert Jido.AgentServer.agent(alice).state.data["greetings"] == 4
    refute Runtime.whereis_member(Jidoka.Jido, topology_id, "bob")

    stop_supervised!({Runtime, topology_id})
    start_supervised!(child)

    assert :ignore = Loader.start(jido: Jidoka.Jido, topology_id: topology_id)

    assert %{agents: 2, active_members: 1, dormant_members: 1} =
             Runtime.status(Jidoka.Jido, topology_id)
  end

  test "rejects a persisted topology member without an enabled specification" do
    topology_id = "loader-drift-test/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}

    assert {:ok, request} =
             "orphan"
             |> AgentDocuments.greeter("Orphan")
             |> Lowerer.lower()

    start_supervised!(child)

    assert :ok =
             Runtime.add_agent(
               Jidoka.Jido,
               topology_id,
               request.id,
               request.jido_definition,
               initial_state: request.initial_state
             )

    assert :ok = Runtime.await_ready(Jidoka.Jido, topology_id)

    assert {:error, {:topology_members_without_definitions, ["orphan"]}} =
             Loader.load(jido: Jidoka.Jido, topology_id: topology_id)
  end

  test "restart completes eager activation after member reconciliation fails" do
    topology_id = "loader-reconcile-test/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}

    insert_spec("eager", "Eager", "eager", %{"greetings" => 1})
    start_supervised!(child)

    assert {:error, :injected_before_activation} =
             Loader.load(
               jido: Jidoka.Jido,
               topology_id: topology_id,
               on_step: fn
                 :before_activation, "eager" -> {:error, :injected_before_activation}
                 _step, _id -> :ok
               end
             )

    assert %{agents: 1, dormant_members: 1} = Runtime.status(Jidoka.Jido, topology_id)

    stop_supervised!({Runtime, topology_id})
    start_supervised!(child)

    assert :ok = Loader.load(jido: Jidoka.Jido, topology_id: topology_id)
    assert %{agents: 1, active_members: 1} = Runtime.status(Jidoka.Jido, topology_id)
  end

  defp insert_spec(id, name, activation, initial_state) do
    request =
      id
      |> AgentDocuments.greeter(name)
      |> Map.update!("initial_state", &Map.merge(&1, initial_state))

    assert {:ok, _agent} =
             Projection.save(request, activation: String.to_existing_atom(activation))

    assert {:ok, _agent} = Projection.start(id)
  end
end
