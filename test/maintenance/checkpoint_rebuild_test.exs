Code.require_file("../../scripts/support/checkpoint_rebuild.exs", __DIR__)

defmodule Jidoka.CheckpointRebuildTest do
  use Jidoka.StorageCase, async: false

  alias Jido.{Agent, Persistence, Signal}
  alias Jido.Agent.Address
  alias Jidoka.Runtime
  alias Jidoka.Runtime.AgentInput

  setup do
    :ok = Runtime.reconcile([])
    on_exit(fn -> if Process.whereis(Jidoka.Jido), do: Runtime.reconcile([]) end)
    definition = Agent.definition(Jidoka.Capabilities.Agents.Counter)
    {:ok, agent} = Agent.instantiate(definition, id: "rebuild_counter")
    address = Address.new!(namespace: "jidoka/primary", id: agent.id)
    entry = %{address: address, agent: agent, revision: 0, agent_revision: 0, server_turn: nil}
    {:ok, entry: entry, definition: definition}
  end

  test "only object field ordering can change in a rebuild plan", %{
    entry: entry,
    definition: definition
  } do
    [{:data, schema}] = definition.schema.fields
    reordered = %{schema | fields: Enum.reverse(schema.fields)}
    candidate = %{definition | schema: %{definition.schema | fields: [data: reordered]}}

    assert {:ok, planned} = JidokaCheckpointRebuild.prepare(entry, candidate)
    assert planned.candidate.state === entry.agent.state
    assert planned.candidate.vsn === entry.agent.vsn
    assert planned.candidate.id === entry.agent.id

    assert {:error, :definition_conflict} =
             JidokaCheckpointRebuild.prepare(entry, %{candidate | signal_source: "/changed"})

    assert {:error, :identity_conflict} =
             JidokaCheckpointRebuild.prepare(
               %{entry | address: %{entry.address | id: "other"}},
               candidate
             )
  end

  test "ordered route changes are not equivalent", %{entry: entry, definition: definition} do
    assert {:error, :definition_conflict} =
             JidokaCheckpointRebuild.prepare(entry, %{
               definition
               | routes: Enum.reverse(definition.routes)
             })
  end

  test "an unfinished turn cannot be exported or saved", %{entry: entry, definition: definition} do
    active = %{entry | server_turn: %{status: :running}}
    assert {:error, :turn_in_flight} = JidokaCheckpointRebuild.prepare(active, definition)
    assert {:error, :turn_in_flight} = JidokaCheckpointRebuild.save(active)
  end

  test "the offline check rejects an active Agent", %{entry: entry, definition: definition} do
    {:ok, input} = AgentInput.new(entry.agent.id, definition, true, :eager)
    assert :ok = Runtime.provision(input, [])
    assert :ok = Runtime.reconcile([input])
    assert_raise MatchError, fn -> JidokaCheckpointRebuild.assert_offline!() end
  end

  test "CAS recompile preserves state and settled turn metadata, then rejects the stale plan", %{
    entry: entry,
    definition: definition
  } do
    {:ok, input} = AgentInput.new(entry.agent.id, definition, true, :lazy)
    signal = Signal.new!("counter.increment", %{"amount" => 2}, source: "/test")
    assert :ok = Runtime.provision(input, [])
    assert {:ok, %{"count" => 2}} = Runtime.call(input, signal, [])
    assert :ok = Runtime.hibernate(input, [])

    assert {:ok, saved, revision, agent_revision, %{status: :completed} = turn} =
             Persistence.load_agent_address(Jidoka.Jido, entry.address)

    exported = %{
      entry
      | agent: saved,
        revision: revision,
        agent_revision: agent_revision,
        server_turn: turn
    }

    assert {:ok, planned} = JidokaCheckpointRebuild.prepare(exported, definition)
    assert :ok = JidokaCheckpointRebuild.save(planned)

    assert {:ok, restored, next_revision, ^agent_revision, ^turn} =
             Persistence.load_agent_address(Jidoka.Jido, entry.address)

    assert next_revision == revision + 1
    assert restored === planned.candidate
    assert restored.state === saved.state
    assert {:error, :conflict} = JidokaCheckpointRebuild.save(planned)

    assert {:ok, ^restored, ^next_revision, ^agent_revision, ^turn} =
             Persistence.load_agent_address(Jidoka.Jido, entry.address)
  end
end
