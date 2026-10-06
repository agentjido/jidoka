defmodule Jidoka.AgentsTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Topology.Runtime
  alias Jidoka.Agents
  alias Jidoka.Agents.{Agent, AgentEvent}
  alias JidokaTest.{AgentDocuments, AshData}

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
                "type" => "jidoka.agent.contract",
                "id" => "alice"
              },
              schema: %{"type" => "object"},
              initial_state: %{"greetings" => 0},
              operations: [
                %{
                  "kind" => "action",
                  "signal_type" => "agent.greet",
                  "action_id" => "actions/greet/v1",
                  "input_schema" => %{"type" => "object"}
                }
              ]
            }} =
             Agents.save(AgentDocuments.greeter("alice", "Alice"))

    assert %Agent{enabled: false, version: 1} = AshData.agent("alice")

    assert %AgentEvent{event_type: "agent.created", subject_version: 1} =
             AshData.events() |> List.first()

    assert %{agents: 0} = Runtime.status(Jidoka.Jido, topology_id)
    assert :ok = Agents.load(opts)
    assert %{agents: 0} = Runtime.status(Jidoka.Jido, topology_id)
    assert {:ok, [%{id: "alice", status: :saved}]} = Agents.list(opts)

    assert {:ok, %{id: "alice", status: :dormant}} =
             Agents.start("alice", opts)

    assert %Agent{enabled: true, version: 2} = AshData.agent("alice")
    assert AshData.count(AgentEvent) == 2
    assert %{agents: 1, dormant_members: 1} = Runtime.status(Jidoka.Jido, topology_id)
  end

  test "create reports when the definition was saved but could not start" do
    id = "saved-not-started"
    opts = [jido: Jidoka.Jido, topology_id: "missing/" <> Ecto.UUID.generate(), timeout: 10]

    assert {:error, {:agent_saved_but_not_started, ^id, _reason}} =
             Agents.create(AgentDocuments.greeter(id, "Saved"), opts)

    assert %Agent{id: ^id, enabled: true, version: 2} = AshData.agent(id)
    assert AshData.count(AgentEvent) == 2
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
        _step, _agent_id -> :ok
      end
    ]

    assert {:error, {:agent_saved_but_not_started, ^id, :injected_after_checkpoint}} =
             Agents.create(AgentDocuments.greeter(id, "Reconcile"), opts)

    assert %Agent{id: ^id, enabled: true, version: 2} = AshData.agent(id)
    assert AshData.count(AgentEvent) == 2

    stop_supervised!({Runtime, topology_id})
    start_supervised!(child)

    assert :ok = Agents.load(jido: Jidoka.Jido, topology_id: topology_id)
    assert %{agents: 1, dormant_members: 1} = Runtime.status(Jidoka.Jido, topology_id)
    assert AshData.count(AgentEvent) == 2
  end

  test "a saved definition runs and Jido restores its latest checkpoint" do
    topology_id = "library-test/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    start_supervised!(child)

    document = AgentDocuments.counter("counter", "Counter", %{"count" => 4})

    assert {:ok, %{id: "counter", status: :dormant}} =
             Agents.create(document, opts)

    assert %{active_members: 0, dormant_members: 1, target_revision: 1} =
             Runtime.status(Jidoka.Jido, topology_id)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Agents.call("counter", "counter.increment", %{}, opts)

    assert {:ok, %{state: %{"count" => 6}}} = Agents.get("counter", opts)

    assert {:ok, [%{id: "counter", state: %{"count" => 6}}]} = Agents.list(opts)

    assert AshData.agent("counter").initial_state["count"] == 4

    server = Runtime.whereis_member(Jidoka.Jido, topology_id, "counter")
    snapshot = Jido.AgentServer.snapshot(server)
    assert %{agent: %{state: %{data: %{"count" => 6}}}, state_version: version} = snapshot
    assert version > 0

    stop_supervised!({Runtime, topology_id})
    start_supervised!(child)
    assert :ok = Agents.load(opts)

    assert {:ok, [%{id: "counter", status: :dormant}]} = Agents.list(opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 8}}}} =
             Agents.call("counter", "counter.increment", %{}, opts)

    assert {:ok, %{state: %{"count" => 8}}} = Agents.get("counter", opts)

    assert AshData.agent("counter").initial_state["count"] == 4
  end

  test "invalid definitions do not write a row or change the topology" do
    topology_id = "invalid-test/" <> Ecto.UUID.generate()
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy})

    document =
      "unsafe"
      |> AgentDocuments.greeter("Unsafe")
      |> put_in(["routes", Access.at(0), "action_id"], "actions/missing/v1")

    assert {:error, _reason} = Agents.create(document, opts)
    refute AshData.agent("unsafe")
    assert AshData.count(AgentEvent) == 0
    assert %{target_revision: 0, agents: 0} = Runtime.status(Jidoka.Jido, topology_id)
  end

  test "get survives a member exit during live state inspection" do
    topology_id = "get-exit-test/" <> Ecto.UUID.generate()
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy})

    assert {:ok, %{status: :dormant}} =
             Agents.create(AgentDocuments.counter("counter", "Counter"), opts)

    assert {:ok, %Jido.Agent{}} = Agents.call("counter", "counter.increment", %{}, opts)

    member = Runtime.whereis_member(Jidoka.Jido, topology_id, "counter")

    assert {:ok, %{id: "counter"}} =
             inspect_while_member_exits(topology_id, member, fn ->
               Agents.get("counter", opts)
             end)
  end

  test "list survives a member exit during live state inspection" do
    topology_id = "list-exit-test/" <> Ecto.UUID.generate()
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy})

    assert {:ok, %{status: :dormant}} =
             Agents.create(AgentDocuments.counter("counter", "Counter"), opts)

    assert {:ok, %Jido.Agent{}} = Agents.call("counter", "counter.increment", %{}, opts)

    member = Runtime.whereis_member(Jidoka.Jido, topology_id, "counter")

    assert {:ok, [%{id: "counter"}]} =
             inspect_while_member_exits(topology_id, member, fn -> Agents.list(opts) end)
  end

  test "external Agent IDs stay validated strings" do
    assert {:error, %Jido.Error.ValidationError{}} =
             Agents.create(AgentDocuments.greeter("Not Valid", "Unsafe"),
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
