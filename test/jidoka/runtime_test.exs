defmodule Jidoka.RuntimeTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jido.Topology.Runtime, as: JidoRuntime
  alias Jidoka.Actors.{DerivedActor, Lowerer, StoredActor}
  alias Jidoka.Runtime
  alias JidokaTest.ActorDocuments

  test "preflights a later conflict before it adds an earlier missing Actor" do
    {topology_id, opts} = start_runtime("preflight-conflict")
    alpha = actor("alpha", activation: :lazy)
    zulu = actor("zulu", activation: :lazy)
    stale_zulu = actor("zulu", activation: :lazy, description: "Stale definition")

    add_raw(topology_id, stale_zulu)
    %{target_revision: revision} = JidoRuntime.status(Jidoka.Jido, topology_id)

    assert {:error, {:actor_definition_conflict, "zulu"}} =
             Runtime.reconcile([alpha, zulu], opts)

    assert %{agents: 1, target_revision: ^revision} =
             JidoRuntime.status(Jidoka.Jido, topology_id)

    assert %{definition: %{agents: [%{key: "zulu"}]}} =
             JidoRuntime.target(Jidoka.Jido, topology_id)
  end

  test "rejects raw and malformed DerivedActor values before mutation" do
    {topology_id, opts} = start_runtime("invalid-input")
    valid = actor("alpha")
    malformed = %{valid | id: "tampered"}

    assert {:error, {:invalid_derived_actor, :expected_derived_actor}} =
             Runtime.reconcile([valid, %{"id" => "raw"}], opts)

    assert %{agents: 0, target_revision: 0} = JidoRuntime.status(Jidoka.Jido, topology_id)

    assert {:error, {:invalid_derived_actor, _reason}} =
             Runtime.reconcile([valid, malformed], opts)

    assert %{agents: 0, target_revision: 0} = JidoRuntime.status(Jidoka.Jido, topology_id)

    assert {:error, {:invalid_derived_actor, {:actor_not_enabled, "disabled"}}} =
             Runtime.reconcile([valid, disabled_actor("disabled")], opts)

    assert %{agents: 0, target_revision: 0} = JidoRuntime.status(Jidoka.Jido, topology_id)
  end

  test "accepts an exact target repeatedly without changing its revision" do
    {_topology_id, opts} = start_runtime("idempotent")
    actors = [actor("alice", activation: :eager), actor("bob", activation: :lazy)]

    assert :ok = Runtime.reconcile(actors, opts)
    assert %{"target_revision" => revision} = Runtime.status(opts)
    assert :ok = Runtime.reconcile(actors, opts)
    assert %{"target_revision" => ^revision, "actors" => 2} = Runtime.status(opts)
  end

  test "returns one JSON-safe Actor-named public status" do
    {_topology_id, opts} = start_runtime("public-status")

    assert %{
             "status" => "ready",
             "ready" => true,
             "activation" => "lazy",
             "actors" => 0,
             "active_members" => 0,
             "dormant_members" => 0,
             "target_revision" => 0,
             "last_error" => nil
           } = status = Runtime.status(opts)

    refute Map.has_key?(status, "agents")
    refute Map.has_key?(status, :agents)
    assert is_binary(Jason.encode!(status))
  end

  test "removes unexpected target members" do
    {topology_id, opts} = start_runtime("unexpected")
    orphan = actor("orphan")
    add_raw(topology_id, orphan)

    assert :ok = Runtime.reconcile([], opts)
    assert %{"actors" => 0, "target_revision" => 2} = Runtime.status(opts)
  end

  test "removes unexpected members while the topology is degraded" do
    {topology_id, opts} = start_runtime("degraded-cleanup")
    actors = [actor("alpha", activation: :eager), actor("beta", activation: :eager)]

    for actor <- actors do
      assert :ok =
               JidoRuntime.add_agent(
                 Jidoka.Jido,
                 topology_id,
                 actor.id,
                 actor.jido_definition,
                 initial_state: actor.initial_state
               )
    end

    assert :ok = JidoRuntime.await_ready(Jidoka.Jido, topology_id)
    target = JidoRuntime.target(Jidoka.Jido, topology_id)

    foreign =
      Enum.map(actors, fn actor ->
        member_id = target.plan.agents["agent/" <> actor.id].id

        {:ok, pid} =
          Jido.start_agent(Jidoka.Jido, actor.jido_definition,
            id: member_id,
            initial_state: actor.initial_state
          )

        pid
      end)

    on_exit(fn -> Enum.each(foreign, &Jido.stop_agent(Jidoka.Jido, &1)) end)

    assert {:error, {:runtime_unavailable, reason}} =
             Runtime.reconcile(actors, Keyword.put(opts, :timeout, 100))

    assert reason in [:activation_timeout, :timeout]

    assert :ok = Runtime.reconcile([], Keyword.put(opts, :timeout, 1_000))
    assert %{definition: %{agents: []}} = JidoRuntime.target(Jidoka.Jido, topology_id)
  end

  test "rejects stale definitions and stale initial state" do
    {definition_id, definition_opts} = start_runtime("definition-conflict")
    current = actor("alice")
    stale = actor("alice", description: "Stale definition")
    add_raw(definition_id, stale)

    assert {:error, {:actor_definition_conflict, "alice"}} =
             Runtime.reconcile([current], definition_opts)

    {state_id, state_opts} = start_runtime("state-conflict")
    stale_state = actor("alice", initial_state: %{"greetings" => 9})
    add_raw(state_id, stale_state)

    assert {:error, {:actor_initial_state_conflict, "alice"}} =
             Runtime.reconcile([current], state_opts)
  end

  test "activates eager Actors and leaves lazy Actors dormant" do
    {_topology_id, opts} = start_runtime("activation")
    eager = actor("eager", activation: :eager)
    lazy = actor("lazy", activation: :lazy)

    assert :ok = Runtime.reconcile([eager, lazy], opts)

    assert %{"actors" => 2, "active_members" => 1, "dormant_members" => 1} =
             Runtime.status(opts)

    assert %{materialized: true, running: true, state: %{"greetings" => 0}, error: nil} =
             Runtime.observe(eager, opts)

    assert %{materialized: true, running: false, state: nil, error: nil} =
             Runtime.observe(lazy, opts)
  end

  test "retries after target update and activation failures" do
    {_target_id, target_opts} = start_runtime("retry-target")
    eager = actor("eager", activation: :eager)

    assert {:error, :injected_after_target_update} =
             Runtime.reconcile(
               [eager],
               Keyword.put(target_opts, :on_step, fn
                 :after_target_update, "eager" -> {:error, :injected_after_target_update}
                 _step, _id -> :ok
               end)
             )

    assert :ok = Runtime.reconcile([eager], target_opts)
    assert %{"active_members" => 1} = Runtime.status(target_opts)

    {_activation_id, activation_opts} = start_runtime("retry-activation")

    assert {:error, :injected_before_activation} =
             Runtime.reconcile(
               [eager],
               Keyword.put(activation_opts, :on_step, fn
                 :before_activation, "eager" -> {:error, :injected_before_activation}
                 _step, _id -> :ok
               end)
             )

    assert %{"dormant_members" => 1} = Runtime.status(activation_opts)
    assert :ok = Runtime.reconcile([eager], activation_opts)
    assert %{"active_members" => 1} = Runtime.status(activation_opts)

    {_remove_id, remove_opts} = start_runtime("retry-remove")
    alice = actor("alice")
    bob = actor("bob")
    assert :ok = Runtime.reconcile([alice, bob], remove_opts)

    assert {:error, :injected_before_remove} =
             Runtime.reconcile(
               [alice],
               Keyword.put(remove_opts, :on_step, fn
                 :before_member_remove, "bob" -> {:error, :injected_before_remove}
                 _step, _id -> :ok
               end)
             )

    assert %{"actors" => 2} = Runtime.status(remove_opts)
    assert :ok = Runtime.reconcile([alice], remove_opts)
    assert %{"actors" => 1} = Runtime.status(remove_opts)
  end

  test "accepts an exact member after a concurrent duplicate add" do
    {topology_id, opts} = start_runtime("duplicate-add")
    alice = actor("alice")

    on_step = fn
      :before_member_add, "alice" ->
        add_raw(topology_id, alice)

      _step, _id ->
        :ok
    end

    assert :ok = Runtime.reconcile([alice], Keyword.put(opts, :on_step, on_step))
    assert %{"actors" => 1, "target_revision" => 1} = Runtime.status(opts)
  end

  test "returns pending and conflict call errors without mutation or dispatch" do
    {topology_id, opts} = start_runtime("call-checks")
    alice = actor("alice")
    signal = signal("hello")

    assert {:error, {:actor_pending, "alice"}} = Runtime.call(alice, signal, opts)
    assert %{"actors" => 0, "target_revision" => 0} = Runtime.status(opts)

    stale = actor("alice", description: "Stale definition")
    add_raw(topology_id, stale)
    %{"target_revision" => revision} = Runtime.status(opts)

    assert {:error, {:actor_definition_conflict, "alice"}} =
             Runtime.call(alice, signal, opts)

    assert %{"active_members" => 0, "target_revision" => ^revision} = Runtime.status(opts)

    {state_id, state_opts} = start_runtime("call-state-checks")
    stale_state = actor("alice", initial_state: %{"greetings" => 9})
    add_raw(state_id, stale_state)

    assert {:error, {:actor_initial_state_conflict, "alice"}} =
             Runtime.call(alice, signal, state_opts)

    assert %{"active_members" => 0, "target_revision" => 1} = Runtime.status(state_opts)
  end

  test "does not call a disabled Actor" do
    {topology_id, opts} = start_runtime("disabled-call")
    enabled = actor("alice")
    disabled = disabled_actor("alice")
    add_raw(topology_id, enabled)

    assert {:error, {:actor_pending, "alice"}} =
             Runtime.call(disabled, signal("hello"), opts)

    assert %{"active_members" => 0} = Runtime.status(opts)
  end

  test "observes current live state and survives a member exit" do
    {_topology_id, opts} = start_runtime("observe-live")
    counter = actor("counter", kind: :counter, activation: :lazy)

    assert :ok = Runtime.reconcile([counter], opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 2}}}} =
             Runtime.call(counter, counter_signal(), opts)

    assert %{materialized: true, running: true, state: %{"count" => 2}, error: nil} =
             Runtime.observe(counter, opts)

    member = JidoRuntime.whereis_member(Jidoka.Jido, opts[:topology_id], "counter")
    :ok = :sys.suspend(member)
    task = Task.async(fn -> Runtime.observe(counter, opts) end)
    monitor = Process.monitor(member)
    Process.exit(member, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^member, :killed}, 1_000

    assert %{materialized: true, running: running, state: state, error: error} =
             Task.await(task, 5_000)

    assert is_boolean(running)
    assert is_nil(state) or is_map(state)
    assert is_nil(error) or match?({:runtime_unavailable, _reason}, error)
  end

  test "restores a lazy member checkpoint on its next call" do
    {topology_id, opts} = start_runtime("checkpoint")
    counter = actor("counter", kind: :counter, activation: :lazy, initial_state: %{"count" => 4})

    assert :ok = Runtime.reconcile([counter], opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Runtime.call(counter, counter_signal(), opts)

    stop_supervised!({JidoRuntime, topology_id})
    start_topology(topology_id)
    assert :ok = Runtime.reconcile([counter], opts)
    assert %{materialized: true, running: false, state: nil} = Runtime.observe(counter, opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 8}}}} =
             Runtime.call(counter, counter_signal(), opts)
  end

  test "normalizes unavailable topology operations" do
    opts = [jido: Jidoka.Jido, topology_id: "missing/" <> Ecto.UUID.generate(), timeout: 10]
    alice = actor("alice")

    assert {:error, {:runtime_unavailable, :topology_not_running}} = Runtime.status(opts)

    assert %{materialized: false, running: false, state: nil} =
             observation =
             Runtime.observe(alice, opts)

    assert {:runtime_unavailable, :topology_not_running} = observation.error
  end

  test "uses the public timeout as one finite deadline" do
    {topology_id, opts} = start_runtime("bounded-timeout")
    controller = JidoRuntime.controller(Jidoka.Jido, topology_id)
    :ok = :sys.suspend(controller)

    try do
      started_at = System.monotonic_time(:millisecond)

      assert {:error, {:runtime_unavailable, :timeout}} =
               Runtime.status(Keyword.put(opts, :timeout, 10))

      assert System.monotonic_time(:millisecond) - started_at < 250

      assert {:error, {:runtime_unavailable, {:invalid_runtime_timeout, :infinity}}} =
               Runtime.status(Keyword.put(opts, :timeout, :infinity))
    after
      :sys.resume(controller)
    end
  end

  test "prepares an inactive definition through the topology boundary" do
    {_topology_id, opts} = start_runtime("prepare-definition")
    source = disabled_actor("alice")

    {:ok, candidate} =
      "alice"
      |> ActorDocuments.greeter("Revised")
      |> Map.put("description", "Revised definition")
      |> Lowerer.lower()

    assert :ok = Runtime.prepare_definition(source, candidate, :preserve, opts)
    assert :ok = Runtime.prepare_definition(source, candidate, :reset, opts)

    assert {:error, {:unsupported_actor_state_policy, :migrate}} =
             Runtime.prepare_definition(source, candidate, :migrate, opts)
  end

  defp start_runtime(label) do
    topology_id = label <> "/" <> Ecto.UUID.generate()
    start_topology(topology_id)
    {topology_id, [jido: Jidoka.Jido, topology_id: topology_id]}
  end

  defp start_topology(topology_id) do
    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy})
  end

  defp actor(id, opts \\ []) do
    kind = Keyword.get(opts, :kind, :greeter)
    activation = Keyword.get(opts, :activation, :lazy)
    description = Keyword.get(opts, :description)
    initial_state = Keyword.get(opts, :initial_state, %{})

    document =
      case kind do
        :greeter ->
          id
          |> ActorDocuments.greeter(String.capitalize(id))
          |> Map.update!("initial_state", &Map.merge(&1, initial_state))

        :counter ->
          ActorDocuments.counter(id, String.capitalize(id), initial_state)
      end

    document = if description, do: Map.put(document, "description", description), else: document
    {:ok, lowered} = Lowerer.lower(document, activation: activation)
    stored = StoredActor.from_document(lowered.document, activation, DateTime.utc_now())
    {:ok, derived} = Lowerer.lower(%{stored | enabled: true})
    derived
  end

  defp disabled_actor(id) do
    {:ok, actor} = Lowerer.lower(ActorDocuments.greeter(id, String.capitalize(id)))
    actor
  end

  defp add_raw(topology_id, %DerivedActor{} = actor) do
    assert :ok =
             JidoRuntime.add_agent(
               Jidoka.Jido,
               topology_id,
               actor.id,
               actor.jido_definition,
               initial_state: actor.initial_state
             )

    assert :ok = JidoRuntime.await_ready(Jidoka.Jido, topology_id)
  end

  defp signal(message) do
    {:ok, signal} = Signal.new("actor.greet", %{"message" => message}, source: "/test")
    signal
  end

  defp counter_signal do
    {:ok, signal} = Signal.new("counter.increment", %{"amount" => 2}, source: "/test")
    signal
  end
end
