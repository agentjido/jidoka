defmodule Jidoka.RuntimeLifecycleTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jido.Topology.Controller
  alias Jido.Topology.Runtime, as: JidoRuntime
  alias Jidoka.Actors
  alias Jidoka.Actors.{ActorEvent, Lowerer, Store, StoredActor}
  alias Jidoka.Runtime
  alias JidokaTest.{ActorDocuments, AshData, FailingPersistenceAdapter}

  test "Runtime maps every lifecycle and requires an exact enabled target" do
    {_topology_id, opts} = start_runtime("runtime-lifecycle")
    actor = derived_actor(ActorDocuments.greeter("alice", "Alice"))

    assert %{lifecycle: :absent, materialized: false, running: false, error: nil} =
             Runtime.observe(actor, opts)

    assert {:error, {:actor_pending, "alice"}} = Runtime.hibernate(actor, opts)
    assert :ok = Runtime.reconcile([actor], opts)

    assert %{lifecycle: :dormant, materialized: true, running: false, error: nil} =
             Runtime.observe(actor, opts)

    assert :ok = Runtime.hibernate(actor, opts)
    assert :ok = Runtime.hibernate(actor, opts)

    assert %{lifecycle: :hibernated, materialized: true, running: false, error: nil} =
             Runtime.observe(actor, opts)

    assert %{"hibernated_members" => 1} = Runtime.status(opts)

    assert :ok = Runtime.thaw(actor, opts)
    assert :ok = Runtime.thaw(actor, opts)

    assert %{lifecycle: :running, materialized: true, running: true, error: nil} =
             Runtime.observe(actor, opts)

    controller = JidoRuntime.controller(Jidoka.Jido, opts[:topology_id])
    assert {:ok, _member, lease} = Controller.checkout_for_call(controller, "alice", 1_000)

    assert {:error, {:runtime_unavailable, {:indeterminate, :hibernate_timeout}}} =
             Runtime.hibernate(actor, Keyword.put(opts, :timeout, 10))

    assert :ok = Controller.release_call(controller, lease)

    {:ok, disabled} = Lowerer.lower(ActorDocuments.greeter("disabled", "Disabled"))

    assert {:error, :actor_must_be_enabled} = Runtime.hibernate(disabled, opts)

    missing_opts = [
      jido: Jidoka.Jido,
      topology_id: "missing/" <> Ecto.UUID.generate(),
      timeout: 10
    ]

    assert %{lifecycle: :unavailable, materialized: false, running: false} =
             unavailable =
             Runtime.observe(actor, missing_opts)

    assert {:runtime_unavailable, :topology_not_running} = unavailable.error
  end

  test "Runtime lifecycle operations reject a stale exact target" do
    {_topology_id, opts} = start_runtime("runtime-conflict")
    current = derived_actor(ActorDocuments.greeter("alice", "Alice"))

    stale =
      "alice"
      |> ActorDocuments.greeter("Alice")
      |> Map.put("description", "Stale")
      |> derived_actor()

    assert :ok = Runtime.reconcile([stale], opts)

    assert {:error, {:actor_definition_conflict, "alice"}} = Runtime.hibernate(current, opts)
    assert {:error, {:actor_definition_conflict, "alice"}} = Runtime.thaw(current, opts)
  end

  test "public Hibernate, Thaw, and automatic thaw preserve versions, events, and state" do
    id = "counter"
    {topology_id, opts} = start_runtime("public-lifecycle")
    document = ActorDocuments.counter(id, "Counter", %{"count" => 4})

    assert {:ok,
            %{
              status: :dormant,
              stored: %{stream_version: 2, definition_version: 1},
              runtime: %{lifecycle: :dormant}
            }} = Jidoka.create_and_enable_actor(document, opts)

    assert AshData.count(ActorEvent) == 2

    assert {:ok,
            %{
              status: :hibernated,
              stored: %{stream_version: 2, definition_version: 1, enabled: true},
              runtime: %{lifecycle: :hibernated, running: false}
            }} = Jidoka.hibernate_actor(id, opts)

    assert {:ok, %{status: :hibernated, stored: %{stream_version: 2}}} =
             Jidoka.hibernate_actor(id, opts)

    assert AshData.count(ActorEvent) == 2

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Jidoka.call(id, "counter.increment", %{}, opts)

    assert {:ok,
            %{
              status: :running,
              stored: %{stream_version: 2, definition_version: 1},
              runtime: %{lifecycle: :running, state: %{"count" => 6}}
            }} = Jidoka.get_actor(id, opts)

    running = JidoRuntime.whereis_member(Jidoka.Jido, topology_id, id)
    monitor = Process.monitor(running)

    assert {:ok, %{status: :hibernated, runtime: %{lifecycle: :hibernated}}} =
             Actors.hibernate(id, opts)

    assert_receive {:DOWN, ^monitor, :process, ^running, {:shutdown, :hibernate}}, 1_000

    assert {:ok,
            %{
              status: :running,
              stored: %{stream_version: 2, definition_version: 1},
              runtime: %{lifecycle: :running, state: %{"count" => 6}}
            }} = Jidoka.thaw_actor(id, opts)

    assert {:ok, %{status: :running, stored: %{stream_version: 2}}} =
             Jidoka.thaw_actor(id, opts)

    assert AshData.count(ActorEvent) == 2
  end

  test "public lifecycle commands reject missing, disabled, pending, and conflicting Actors" do
    {_topology_id, opts} = start_runtime("public-rejections")

    assert {:error, :actor_not_found} = Actors.hibernate("missing", opts)
    assert {:error, :actor_not_found} = Actors.thaw("missing", opts)

    disabled_document = ActorDocuments.greeter("disabled", "Disabled")
    assert {:ok, _actor} = Actors.create(disabled_document, opts)
    assert {:error, :actor_must_be_enabled} = Actors.hibernate("disabled", opts)
    assert {:error, :actor_must_be_enabled} = Actors.thaw("disabled", opts)

    pending_document = ActorDocuments.greeter("pending", "Pending")
    revised = Map.put(pending_document, "name", "Pending revised")
    assert {:ok, _actor} = Actors.create(pending_document, opts)
    assert {:ok, lowered} = Lowerer.lower(revised)

    assert {:ok, %StoredActor{definition_status: :reset_pending}} =
             Store.revise(lowered, state_policy: :reset)

    assert {:error, :actor_definition_pending} = Actors.hibernate("pending", opts)
    assert {:error, :actor_definition_pending} = Actors.thaw("pending", opts)

    current_document = ActorDocuments.greeter("conflict", "Current")
    stale_document = Map.put(current_document, "description", "Stale")
    assert {:ok, _actor} = Actors.create(current_document, opts)
    assert {:ok, %StoredActor{enabled: true}} = Store.enable("conflict")
    assert :ok = Runtime.reconcile([derived_actor(stale_document)], opts)

    assert {:error, {:actor_definition_conflict, "conflict"}} =
             Actors.hibernate("conflict", opts)

    assert {:error, {:actor_definition_conflict, "conflict"}} = Actors.thaw("conflict", opts)

    unavailable_opts = [
      jido: Jidoka.Jido,
      topology_id: "missing/" <> Ecto.UUID.generate(),
      timeout: 10
    ]

    assert {:ok, _actor} =
             Actors.create(ActorDocuments.greeter("unavailable", "Unavailable"), unavailable_opts)

    assert {:ok, %StoredActor{enabled: true}} = Store.enable("unavailable")

    assert {:error, {:runtime_unavailable, :topology_not_running}} =
             Actors.hibernate("unavailable", unavailable_opts)

    assert {:error, {:runtime_unavailable, :topology_not_running}} =
             Actors.thaw("unavailable", unavailable_opts)
  end

  test "eager reconciliation does not wake a hibernated Actor and disable clears the marker" do
    {topology_id, opts} = start_runtime("reconcile-hibernated")
    eager_opts = Keyword.put(opts, :activation, :eager)

    assert {:ok, %{status: :running}} =
             Actors.create_and_enable(ActorDocuments.counter("alice", "Alice"), eager_opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 2}}}} =
             Actors.call("alice", "counter.increment", %{}, opts)

    assert {:ok, %{status: :hibernated, stored: %{stream_version: 2}}} =
             Actors.hibernate("alice", opts)

    assert {:ok, %{status: :dormant}} =
             Actors.create_and_enable(ActorDocuments.greeter("bob", "Bob"), opts)

    assert {:ok, %{status: :hibernated, runtime: %{lifecycle: :hibernated}}} =
             Actors.get("alice", opts)

    assert JidoRuntime.whereis_member(Jidoka.Jido, topology_id, "alice") == nil

    assert {:ok,
            %{
              status: :saved,
              stored: %{enabled: false, stream_version: 3, definition_version: 1},
              runtime: %{lifecycle: :absent}
            }} = Actors.disable("alice", opts)

    assert {:error, :actor_not_found} =
             Actors.call("alice", "counter.increment", %{}, opts)

    assert {:ok, %{status: :running, stored: %{stream_version: 4}}} =
             Actors.enable("alice", opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 4}}}} =
             Actors.call("alice", "counter.increment", %{}, opts)
  end

  test "a topology restart loses the volatile marker and reapplies activation" do
    {topology_id, opts} = start_runtime("restart-lifecycle")
    eager_opts = Keyword.put(opts, :activation, :eager)

    assert {:ok, %{status: :running}} =
             Actors.create_and_enable(ActorDocuments.greeter("eager", "Eager"), eager_opts)

    assert {:ok, %{status: :dormant}} =
             Actors.create_and_enable(ActorDocuments.greeter("lazy", "Lazy"), opts)

    assert {:ok, %{status: :hibernated}} = Actors.hibernate("eager", opts)
    assert {:ok, %{status: :hibernated}} = Actors.hibernate("lazy", opts)

    stop_supervised!({JidoRuntime, topology_id})
    start_topology(Jidoka.Jido, topology_id)
    assert :ok = Actors.reconcile(opts)

    assert {:ok, %{status: :running, runtime: %{lifecycle: :running}}} =
             Actors.get("eager", opts)

    assert {:ok, %{status: :dormant, runtime: %{lifecycle: :dormant}}} =
             Actors.get("lazy", opts)
  end

  test "failed and indeterminate lifecycle operations retain observable runtime state" do
    control = start_supervised!({Agent, fn -> :ok end})
    jido = :jidoka_runtime_lifecycle_failure

    start_supervised!(
      {Jido,
       name: jido,
       namespace: "jidoka/runtime-lifecycle-failure",
       persistence: {FailingPersistenceAdapter, table: jido, control: control}},
      id: jido
    )

    {topology_id, opts} = start_runtime(jido, "runtime-failures")
    actor = derived_actor(ActorDocuments.counter("counter", "Counter"))
    assert :ok = Runtime.reconcile([actor], opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 2}}}} =
             Runtime.call(actor, counter_signal(), opts)

    Agent.update(control, fn _current -> {:write_error, :storage_unavailable} end)

    assert {:error, {:runtime_unavailable, {:indeterminate, :storage_unavailable}}} =
             Runtime.hibernate(actor, opts)

    assert %{lifecycle: :running, state: %{"count" => 2}} = Runtime.observe(actor, opts)

    Agent.update(control, fn _current -> :ok end)
    assert :ok = Runtime.hibernate(actor, opts)
    assert JidoRuntime.whereis_member(jido, topology_id, "counter") == nil

    Agent.update(control, fn _current -> {:read_error, :storage_unavailable} end)

    assert {:error, {:runtime_unavailable, {:thaw_failed, "agent/counter", _reason}}} =
             Runtime.thaw(actor, opts)

    assert %{
             lifecycle: :hibernated,
             running: false,
             error: {:runtime_unavailable, _reason}
           } = Runtime.observe(actor, opts)

    Agent.update(control, fn _current -> :ok end)
    assert :ok = Runtime.thaw(actor, opts)
    assert %{lifecycle: :running, state: %{"count" => 2}} = Runtime.observe(actor, opts)
  end

  defp start_runtime(label), do: start_runtime(Jidoka.Jido, label)

  defp start_runtime(jido, label) do
    topology_id = label <> "/" <> Ecto.UUID.generate()
    start_topology(jido, topology_id)
    {topology_id, [jido: jido, topology_id: topology_id]}
  end

  defp start_topology(jido, topology_id) do
    start_supervised!({Jidoka.Topology, jido: jido, id: topology_id, activation: :lazy})
  end

  defp derived_actor(document) do
    {:ok, lowered} = Lowerer.lower(document)
    stored = StoredActor.from_document(lowered.document, :lazy, DateTime.utc_now())
    {:ok, actor} = Lowerer.lower(%{stored | enabled: true})
    actor
  end

  defp counter_signal do
    {:ok, signal} = Signal.new("counter.increment", %{"amount" => 2}, source: "/test")
    signal
  end
end
