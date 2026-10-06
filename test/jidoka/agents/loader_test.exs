defmodule Jidoka.Agents.LoaderTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Topology.Runtime
  alias Jidoka.Agents.{Agent, Domain, Loader, Lowerer, Store, StoredAgent}
  alias JidokaTest.AgentDocuments

  test "loads saved definitions with explicit initial state and activation policy" do
    topology_id = "loader-test/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}

    insert_spec("alice", "Alice", "eager", %{"greetings" => 4})
    insert_spec("bob", "Bob", "lazy", %{"greetings" => 2})

    start_supervised!(child)

    assert :ignore = Loader.start(jido: Jidoka.Jido, topology_id: topology_id)

    assert %{
             agents: 2,
             active_members: 1,
             dormant_members: 1,
             target_revision: revision
           } =
             Runtime.status(Jidoka.Jido, topology_id)

    alice = Runtime.whereis_member(Jidoka.Jido, topology_id, "alice")
    assert is_pid(alice)
    live_alice = Jido.AgentServer.agent(alice)
    assert live_alice.state.data["greetings"] == 4

    assert {:ok, stored_alice} = Store.get("alice")
    assert {:ok, derived_alice} = stored_alice |> StoredAgent.document() |> Lowerer.lower()

    assert %{definition: %{agents: target_agents}} =
             Runtime.target(Jidoka.Jido, topology_id)

    target_alice = Enum.find(target_agents, &(&1.key == "alice"))
    assert target_alice.definition === derived_alice.jido_definition
    assert target_alice.initial_state === derived_alice.initial_state

    assert %{
             id: ^topology_id,
             key: "agent/alice"
           } = live_alice.metadata["jido.topology"]

    normalized_live = %{
      live_alice
      | id: nil,
        state: nil,
        metadata: Map.delete(live_alice.metadata, "jido.topology")
    }

    assert normalized_live === derived_alice.jido_definition

    refute Runtime.whereis_member(Jidoka.Jido, topology_id, "bob")

    assert :ok = Loader.load(jido: Jidoka.Jido, topology_id: topology_id)

    assert %{
             agents: 2,
             active_members: 1,
             dormant_members: 1,
             target_revision: ^revision
           } =
             Runtime.status(Jidoka.Jido, topology_id)

    assert Runtime.whereis_member(Jidoka.Jido, topology_id, "alice") === alice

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

  test "rejects a runtime member built from a stale derived definition" do
    topology_id = "loader-definition-conflict/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}
    document = AgentDocuments.greeter("alice", "Alice")

    assert {:ok, _agent} = Store.save(document)
    assert {:ok, _agent} = Store.start("alice")

    stale_document = Map.put(document, "description", "A stale definition")
    assert {:ok, stale} = Lowerer.lower(stale_document)

    start_supervised!(child)

    assert :ok =
             Runtime.add_agent(
               Jidoka.Jido,
               topology_id,
               "alice",
               stale.jido_definition,
               initial_state: stale.initial_state
             )

    assert :ok = Runtime.await_ready(Jidoka.Jido, topology_id)

    assert {:error, {:agent_definition_conflict, "alice"}} =
             Loader.load(jido: Jidoka.Jido, topology_id: topology_id)

    assert %{definition: %{agents: [%{definition: definition}]}} =
             Runtime.target(Jidoka.Jido, topology_id)

    assert definition === stale.jido_definition
  end

  test "rejects a runtime member built with different initial state" do
    topology_id = "loader-state-conflict/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}
    document = AgentDocuments.greeter("alice", "Alice")

    assert {:ok, stored} = Store.save(document)
    assert {:ok, _agent} = Store.start("alice")
    assert {:ok, request} = stored |> StoredAgent.document() |> Lowerer.lower()

    stale_state = put_in(request.initial_state, [:data, "greetings"], 9)

    start_supervised!(child)

    assert :ok =
             Runtime.add_agent(
               Jidoka.Jido,
               topology_id,
               "alice",
               request.jido_definition,
               initial_state: stale_state
             )

    assert :ok = Runtime.await_ready(Jidoka.Jido, topology_id)

    assert {:error, {:agent_initial_state_conflict, "alice"}} =
             Loader.load(jido: Jidoka.Jido, topology_id: topology_id)

    assert %{definition: %{agents: [%{initial_state: ^stale_state}]}} =
             Runtime.target(Jidoka.Jido, topology_id)
  end

  test "validates every stored projection before it adds an earlier valid member" do
    topology_id = "loader-invalid-projection/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}

    insert_spec("alpha", "Alpha", "lazy", %{})

    assert {:ok, _agent} = Store.save(AgentDocuments.greeter("broken", "Broken"))
    assert {:ok, _agent} = Store.start("broken")

    assert {:ok, record} = Ash.get(Agent, "broken", domain: Domain, authorize?: false)

    invalid_definition =
      put_in(record.definition, ["routes", Access.at(0), "action_id"], "actions/missing/v1")

    assert {:ok, _record} =
             record
             |> Ash.Changeset.for_update(:update, %{definition: invalid_definition})
             |> Ash.update(domain: Domain, authorize?: false)

    start_supervised!(child)

    assert {:error, {:invalid_agent_projection, "broken", _reason}} =
             Loader.load(jido: Jidoka.Jido, topology_id: topology_id)

    assert %{agents: 0, target_revision: 0} = Runtime.status(Jidoka.Jido, topology_id)
    refute Runtime.whereis_member(Jidoka.Jido, topology_id, "alpha")
  end

  defp insert_spec(id, name, activation, initial_state) do
    request =
      id
      |> AgentDocuments.greeter(name)
      |> Map.update!("initial_state", &Map.merge(&1, initial_state))

    assert {:ok, _agent} =
             Store.save(request, activation: String.to_existing_atom(activation))

    assert {:ok, _agent} = Store.start(id)
  end
end
