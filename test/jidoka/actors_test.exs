defmodule Jidoka.ActorsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors
  alias Jidoka.Runtime
  alias Jidoka.Actors.{Actor, ActorEvent}
  alias JidokaTest.{ActorDocuments, AshData}

  test "save and start are separate product operations" do
    topology_id = "save-start-test/" <> Ecto.UUID.generate()
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy})

    assert {:ok,
            %{
              id: "alice",
              name: "Alice",
              source: :data_defined,
              status: :saved,
              contract: %{
                "type" => "jidoka.actor.contract",
                "id" => "alice"
              },
              schema: %{"type" => "object"},
              initial_state: %{"greetings" => 0},
              operations: [
                %{
                  "kind" => "action",
                  "signal_type" => "actor.greet",
                  "action_id" => "actions/greet/v1",
                  "input_schema" => %{"type" => "object"}
                }
              ]
            }} =
             Actors.save(ActorDocuments.greeter("alice", "Alice"))

    assert %Actor{enabled: false, version: 1} = AshData.actor("alice")

    assert %ActorEvent{event_type: "actor.created", subject_version: 1} =
             AshData.events() |> List.first()

    assert %{agents: 0} = Runtime.status(opts)
    assert :ok = Actors.load(opts)
    assert %{agents: 0} = Runtime.status(opts)
    assert {:ok, [%{id: "alice", status: :saved}]} = Actors.list(opts)

    assert {:ok, %{id: "alice", status: :dormant}} =
             Actors.start("alice", opts)

    assert %Actor{enabled: true, version: 2} = AshData.actor("alice")
    assert AshData.count(ActorEvent) == 2
    assert %{agents: 1, dormant_members: 1} = Runtime.status(opts)
  end

  test "create reports when the definition was saved but could not start" do
    id = "saved-not-started"
    opts = [jido: Jidoka.Jido, topology_id: "missing/" <> Ecto.UUID.generate(), timeout: 10]

    assert {:error, {:actor_saved_but_not_materialized, ^id, _reason}} =
             Actors.create(ActorDocuments.greeter(id, "Saved"), opts)

    assert %Actor{id: ^id, enabled: true, version: 2} = AshData.actor(id)
    assert AshData.count(ActorEvent) == 2
  end

  test "restart reconciles committed intent after a topology update failure" do
    id = "reconcile-after-target"
    topology_id = "reconcile/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}

    start_supervised!(child)

    opts = [
      jido: Jidoka.Jido,
      topology_id: topology_id,
      on_step: fn
        :after_target_update, ^id -> {:error, :injected_after_checkpoint}
        _step, _actor_id -> :ok
      end
    ]

    assert {:error, {:actor_saved_but_not_materialized, ^id, :injected_after_checkpoint}} =
             Actors.create(ActorDocuments.greeter(id, "Reconcile"), opts)

    assert %Actor{id: ^id, enabled: true, version: 2} = AshData.actor(id)
    assert AshData.count(ActorEvent) == 2

    stop_supervised!({Jido.Topology.Runtime, topology_id})
    start_supervised!(child)

    assert :ok = Actors.load(jido: Jidoka.Jido, topology_id: topology_id)

    assert %{agents: 1, dormant_members: 1} =
             Runtime.status(jido: Jidoka.Jido, topology_id: topology_id)

    assert AshData.count(ActorEvent) == 2
  end

  test "a saved definition runs and Jido restores its latest checkpoint" do
    topology_id = "library-test/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    start_supervised!(child)

    document = ActorDocuments.counter("counter", "Counter", %{"count" => 4})

    assert {:ok, %{id: "counter", status: :dormant}} =
             Actors.create(document, opts)

    assert %{active_members: 0, dormant_members: 1, target_revision: 1} =
             Runtime.status(opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Actors.call("counter", "counter.increment", %{}, opts)

    assert {:ok, %{state: %{"count" => 6}}} = Actors.get("counter", opts)

    assert {:ok, [%{id: "counter", state: %{"count" => 6}}]} = Actors.list(opts)

    assert AshData.actor("counter").initial_state["count"] == 4

    stop_supervised!({Jido.Topology.Runtime, topology_id})
    start_supervised!(child)
    assert :ok = Actors.load(opts)

    assert {:ok, [%{id: "counter", status: :dormant}]} = Actors.list(opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 8}}}} =
             Actors.call("counter", "counter.increment", %{}, opts)

    assert {:ok, %{state: %{"count" => 8}}} = Actors.get("counter", opts)

    assert AshData.actor("counter").initial_state["count"] == 4
  end

  test "invalid definitions do not write a row or change the topology" do
    topology_id = "invalid-test/" <> Ecto.UUID.generate()
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy})

    document =
      "unsafe"
      |> ActorDocuments.greeter("Unsafe")
      |> put_in(["routes", Access.at(0), "action_id"], "actions/missing/v1")

    assert {:error, _reason} = Actors.create(document, opts)
    refute AshData.actor("unsafe")
    assert AshData.count(ActorEvent) == 0
    assert %{target_revision: 0, agents: 0} = Runtime.status(opts)
  end

  test "external Actor IDs stay validated strings" do
    assert {:error, %Jido.Error.ValidationError{}} =
             Actors.create(ActorDocuments.greeter("Not Valid", "Unsafe"),
               jido: Jidoka.Jido,
               topology_id: "unused"
             )
  end
end
