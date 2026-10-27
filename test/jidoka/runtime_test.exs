defmodule Jidoka.RuntimeTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jidoka.Actors.{Lowerer, StoredActor}
  alias Jidoka.Runtime
  alias JidokaTest.ActorDocuments

  defmodule ListingFailureJido do
    def list_agents, do: {:error, :registry_unavailable}
  end

  defmodule SlowJido do
    alias Jido.Agent.Ref

    def agent_ref(id), do: Ref.new(namespace: "jidoka/test/slow", id: id)
    def resolve_agent(_ref), do: {:ok, Process.whereis(__MODULE__)}
    def agent(_ref, _timeout), do: Elixir.Agent.get(__MODULE__, & &1)

    def call(_ref, _signal, _opts) do
      Process.sleep(200)
      {:error, :unexpected_completion}
    end
  end

  setup do
    :ok = Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Runtime.reconcile([])
    end)

    :ok
  end

  test "the pool has one unique registration for each live Actor ID" do
    alice = actor("alice", activation: :eager)

    assert :ok = Runtime.reconcile([alice])
    assert :ok = Runtime.reconcile([alice])

    assert [{"alice", pid}] = Jidoka.Jido.list_agents()
    assert is_pid(pid)

    assert %{
             "status" => "ready",
             "ready" => true,
             "actors" => 1,
             "running_actors" => 1,
             "last_error" => nil
           } = Runtime.status([])
  end

  test "eager Actors start and lazy Actors stay dormant" do
    eager = actor("eager", activation: :eager)
    lazy = actor("lazy", activation: :lazy)

    assert :ok = Runtime.reconcile([eager, lazy])

    assert %{lifecycle: :running, running: true, state: %{"greetings" => 0}} =
             Runtime.observe(eager, [])

    assert %{lifecycle: :dormant, running: false, state: nil, error: nil} =
             Runtime.observe(lazy, [])

    assert Enum.map(Jidoka.Jido.list_agents(), &elem(&1, 0)) == ["eager"]
  end

  test "a lazy call starts the Actor and later restores its checkpoint" do
    counter =
      actor("counter",
        kind: :counter,
        activation: :lazy,
        initial_state: %{"count" => 4}
      )

    assert :ok = Runtime.reconcile([counter])
    assert %{lifecycle: :dormant} = Runtime.observe(counter, [])

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Runtime.call(counter, counter_signal(), [])

    assert :ok = Runtime.hibernate(counter, [])
    assert %{lifecycle: :hibernated, running: false} = Runtime.observe(counter, [])

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 8}}}} =
             Runtime.call(counter, counter_signal(), [])
  end

  test "dispatch does not restart an Actor that is not live" do
    counter = actor("dispatch-only", kind: :counter, activation: :lazy)

    assert :ok = Runtime.reconcile([counter])

    assert {:error, {:runtime_unavailable, :actor_not_running}} =
             Runtime.dispatch(counter, counter_signal(), [])

    assert [] = Jidoka.Jido.list_agents()
  end

  test "reconciliation persists and stops live Actors that are no longer enabled" do
    counter = actor("counter", kind: :counter, activation: :eager)

    assert :ok = Runtime.reconcile([counter])
    assert [{"counter", _pid}] = Jidoka.Jido.list_agents()

    assert :ok = Runtime.reconcile([])
    assert [] = Jidoka.Jido.list_agents()
    assert %{lifecycle: :hibernated, running: false} = Runtime.observe(counter, [])
  end

  test "a conflicting live definition fails before reconciliation changes the pool" do
    stale = actor("zulu", activation: :eager, description: "Stale")
    current = actor("zulu", activation: :eager)
    missing = actor("alpha", activation: :eager)

    assert :ok = Runtime.reconcile([stale])

    assert {:error, {:actor_definition_conflict, "zulu"}} =
             Runtime.reconcile([missing, current])

    assert Enum.map(Jidoka.Jido.list_agents(), &elem(&1, 0)) == ["zulu"]
  end

  test "definition preparation preserves or resets an inactive checkpoint" do
    source = actor("counter", kind: :counter, activation: :lazy)
    preserved = actor("counter", kind: :counter, activation: :lazy, description: "Preserved")

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 2}}}} =
             Runtime.call(source, counter_signal(), [])

    assert :ok = Runtime.hibernate(source, [])
    assert :ok = Runtime.prepare_definition(source, preserved, :preserve, [])
    assert :ok = Runtime.thaw(preserved, [])
    assert %{state: %{"count" => 2}} = Runtime.observe(preserved, [])

    assert :ok = Runtime.hibernate(preserved, [])

    reset =
      actor("counter",
        kind: :counter,
        activation: :lazy,
        description: "Reset",
        initial_state: %{"count" => 10}
      )

    assert :ok = Runtime.prepare_definition(preserved, reset, :reset, [])
    assert :ok = Runtime.thaw(reset, [])
    assert %{state: %{"count" => 10}} = Runtime.observe(reset, [])
  end

  test "invalid Actors and unavailable pools fail before mutation" do
    valid = actor("valid")
    malformed = %{valid | id: "changed"}
    disabled = disabled_actor("disabled")

    assert {:error, {:invalid_derived_actor, :expected_derived_actor}} =
             Runtime.reconcile([valid, %{"id" => "raw"}], [])

    assert {:error, {:invalid_derived_actor, _reason}} = Runtime.reconcile([malformed], [])

    assert {:error, {:invalid_derived_actor, {:actor_not_enabled, "disabled"}}} =
             Runtime.reconcile([disabled], [])

    assert {:error, {:runtime_unavailable, :pool_not_running}} =
             Runtime.status(jido: :missing_jidoka_pool)

    assert {:error, {:runtime_unavailable, {:invalid_runtime_options, [:scope_id]}}} =
             Runtime.status(scope_id: "unsupported")
  end

  test "reconciliation reports an Agent listing failure" do
    start_fake_pool(ListingFailureJido, nil)

    assert {:error, {:runtime_unavailable, :registry_unavailable}} =
             Runtime.reconcile([], jido: ListingFailureJido)
  end

  test "a dispatch timeout reports an indeterminate result without exiting the caller" do
    counter = actor("slow-dispatch", kind: :counter)
    {:ok, live} = Jido.Agent.instantiate(counter.jido_definition, id: counter.id)
    start_fake_pool(SlowJido, live)

    assert {:error, {:indeterminate, :call_timeout}} =
             Runtime.dispatch(counter, counter_signal(), jido: SlowJido, timeout: 20)

    assert Process.alive?(self())
  end

  defp actor(id, opts \\ []) do
    kind = Keyword.get(opts, :kind, :greeter)
    activation = Keyword.get(opts, :activation, :lazy)
    description = Keyword.get(opts, :description)
    initial_state = Keyword.get(opts, :initial_state, %{})

    document =
      case kind do
        :greeter ->
          ActorDocuments.greeter(id, String.capitalize(id), initial_state)

        :counter ->
          ActorDocuments.counter(id, String.capitalize(id), initial_state)
      end

    document =
      if description do
        document
        |> Map.put("description", description)
        |> put_in(["definition", "definition", "description"], description)
      else
        document
      end

    {:ok, lowered} = Lowerer.lower(document, activation: activation)
    stored = StoredActor.from_document(lowered.document, activation, DateTime.utc_now())
    {:ok, derived} = Lowerer.lower(%{stored | enabled: true})
    derived
  end

  defp disabled_actor(id) do
    {:ok, actor} = Lowerer.lower(ActorDocuments.greeter(id, String.capitalize(id)))
    actor
  end

  defp counter_signal do
    Signal.new!("counter.increment", %{"amount" => 2}, source: "/test")
  end

  defp start_fake_pool(jido, state) do
    for {name, initial} <- [
          {jido, state},
          {Jido.registry_name(jido), nil},
          {Jido.agent_supervisor_name(jido), nil}
        ] do
      start_supervised!(%{
        id: name,
        start: {Elixir.Agent, :start_link, [fn -> initial end, [name: name]]}
      })
    end
  end
end
