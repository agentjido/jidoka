defmodule Jidoka.ActorsTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Topology.Runtime
  alias Jidoka.Actors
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

    assert %{agents: 0} = Runtime.status(Jidoka.Jido, topology_id)
    assert :ok = Actors.load(opts)
    assert %{agents: 0} = Runtime.status(Jidoka.Jido, topology_id)
    assert {:ok, [%{id: "alice", status: :saved}]} = Actors.list(opts)

    assert {:ok, %{id: "alice", status: :dormant}} =
             Actors.start("alice", opts)

    assert %Actor{enabled: true, version: 2} = AshData.actor("alice")
    assert AshData.count(ActorEvent) == 2
    assert %{agents: 1, dormant_members: 1} = Runtime.status(Jidoka.Jido, topology_id)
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

    stop_supervised!({Runtime, topology_id})
    start_supervised!(child)

    assert :ok = Actors.load(jido: Jidoka.Jido, topology_id: topology_id)
    assert %{agents: 1, dormant_members: 1} = Runtime.status(Jidoka.Jido, topology_id)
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
             Runtime.status(Jidoka.Jido, topology_id)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Actors.call("counter", "counter.increment", %{}, opts)

    assert {:ok, %{state: %{"count" => 6}}} = Actors.get("counter", opts)

    assert {:ok, [%{id: "counter", state: %{"count" => 6}}]} = Actors.list(opts)

    assert AshData.actor("counter").initial_state["count"] == 4

    server = Runtime.whereis_member(Jidoka.Jido, topology_id, "counter")
    snapshot = Jido.AgentServer.snapshot(server)
    assert %{agent: %{state: %{data: %{"count" => 6}}}, state_version: version} = snapshot
    assert version > 0

    stop_supervised!({Runtime, topology_id})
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
    assert %{target_revision: 0, agents: 0} = Runtime.status(Jidoka.Jido, topology_id)
  end

  test "get survives a member exit during live state inspection" do
    topology_id = "get-exit-test/" <> Ecto.UUID.generate()
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy})

    assert {:ok, %{status: :dormant}} =
             Actors.create(ActorDocuments.counter("counter", "Counter"), opts)

    assert {:ok, %Jido.Agent{}} = Actors.call("counter", "counter.increment", %{}, opts)

    member = Runtime.whereis_member(Jidoka.Jido, topology_id, "counter")

    assert {:ok, %{id: "counter"}} =
             inspect_while_member_exits(topology_id, member, fn ->
               Actors.get("counter", opts)
             end)
  end

  test "list survives a member exit during live state inspection" do
    topology_id = "list-exit-test/" <> Ecto.UUID.generate()
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy})

    assert {:ok, %{status: :dormant}} =
             Actors.create(ActorDocuments.counter("counter", "Counter"), opts)

    assert {:ok, %Jido.Agent{}} = Actors.call("counter", "counter.increment", %{}, opts)

    member = Runtime.whereis_member(Jidoka.Jido, topology_id, "counter")

    assert {:ok, [%{id: "counter"}]} =
             inspect_while_member_exits(topology_id, member, fn -> Actors.list(opts) end)
  end

  test "external Actor IDs stay validated strings" do
    assert {:error, %Jido.Error.ValidationError{}} =
             Actors.create(ActorDocuments.greeter("Not Valid", "Unsafe"),
               jido: Jidoka.Jido,
               topology_id: "unused"
             )
  end

  defp inspect_while_member_exits(topology_id, member, operation) do
    controller = Runtime.controller(Jidoka.Jido, topology_id)

    controller_runtime =
      controller
      |> Supervisor.which_children()
      |> Enum.find_value(fn
        {Jido.Topology.Controller.Runtime, pid, :worker, _modules} -> pid
        _child -> nil
      end)

    assert is_pid(controller_runtime)
    :ok = :sys.suspend(member)
    assert 1 = :erlang.trace(controller_runtime, true, [:send])
    task = Task.async(operation)

    assert_receive {:trace, ^controller_runtime, :send, {:"$gen_call", _from, :agent}, ^member},
                   1_000

    monitor = Process.monitor(member)
    Process.exit(member, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^member, :killed}, 1_000

    result = Task.await(task, 5_000)
    assert 1 = :erlang.trace(controller_runtime, false, [:send])
    result
  end
end
