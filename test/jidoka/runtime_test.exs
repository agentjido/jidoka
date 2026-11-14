defmodule Jidoka.RuntimeTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jidoka.Agents.{DerivedAgent, Lowerer, StoredAgent}
  alias Jidoka.Runtime
  alias JidokaTest.AgentDocuments

  defmodule ListingFailureJido do
    def list_agents, do: {:error, :registry_unavailable}
  end

  defmodule SlowJido do
    alias Jido.Agent.Address, as: Ref

    def agent_address(id), do: Ref.new(namespace: "jidoka/test/slow", id: id)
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

  test "provision creates and confirms one exact inactive durable Agent" do
    disabled = disabled_agent("provisioned")

    assert :ok = Runtime.provision(disabled, [])
    assert :ok = Runtime.provision(disabled, [])
    assert :ok = Runtime.confirm_provisioned(disabled, [])

    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, disabled.id)
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)

    assert {:ok, saved, 0, 0, nil} =
             Jido.Persistence.load_agent_address(Jidoka.Jido, address, instance: Jidoka.Jido)

    assert saved.id == disabled.id
  end

  test "the pool has one unique registration for each live Agent ID" do
    alice = agent("alice", activation: :eager)
    provision!(alice)

    assert :ok = Runtime.reconcile([alice])
    assert :ok = Runtime.reconcile([alice])

    assert [{"alice", pid}] = Jido.list_agents(Jidoka.Jido)
    assert is_pid(pid)

    assert %{
             "status" => "ready",
             "ready" => true,
             "agents" => 1,
             "running_agents" => 1,
             "last_error" => nil
           } = Runtime.status([])
  end

  test "eager Agents start and lazy Agents stay passivated" do
    eager = agent("eager", activation: :eager)
    lazy = agent("lazy", activation: :lazy)
    provision!(eager)
    provision!(lazy)

    assert :ok = Runtime.reconcile([eager, lazy])

    assert %{lifecycle: :running, running: true, state: %{"greetings" => 0}} =
             Runtime.observe(eager, [])

    assert %{lifecycle: :hibernated, running: false, state: nil, error: nil} =
             Runtime.observe(lazy, [])

    assert Enum.map(Jido.list_agents(Jidoka.Jido), &elem(&1, 0)) == ["eager"]
  end

  test "a lazy call starts the Agent and later restores its checkpoint" do
    counter =
      agent("counter",
        kind: :counter,
        activation: :lazy,
        initial_state: %{"count" => 4}
      )

    provision!(counter)
    assert :ok = Runtime.reconcile([counter])
    assert %{lifecycle: :hibernated} = Runtime.observe(counter, [])

    assert {:ok, %{"count" => 6}} =
             Runtime.call(counter, counter_signal(), [])

    assert :ok = Runtime.hibernate(counter, [])
    assert %{lifecycle: :hibernated, running: false} = Runtime.observe(counter, [])

    assert {:ok, %{"count" => 8}} =
             Runtime.call(counter, counter_signal(), [])
  end

  test "dispatch does not restart an Agent that is not live" do
    counter = agent("dispatch-only", kind: :counter, activation: :lazy)
    provision!(counter)

    assert :ok = Runtime.reconcile([counter])

    assert {:error, {:runtime_unavailable, :agent_not_running}} =
             Runtime.dispatch(counter, counter_signal(), [])

    assert [] = Jido.list_agents(Jidoka.Jido)
  end

  test "reconciliation persists and stops live Agents that are no longer enabled" do
    counter = agent("counter", kind: :counter, activation: :eager)
    provision!(counter)

    assert :ok = Runtime.reconcile([counter])
    assert [{"counter", _pid}] = Jido.list_agents(Jidoka.Jido)

    assert :ok = Runtime.reconcile([])
    assert [] = Jido.list_agents(Jidoka.Jido)
    assert %{lifecycle: :hibernated, running: false} = Runtime.observe(counter, [])
  end

  test "a conflicting live definition fails before reconciliation changes the pool" do
    stale = agent("zulu", activation: :eager, description: "Stale")
    current = agent("zulu", activation: :eager)
    missing = agent("alpha", activation: :eager)
    provision!(stale)
    provision!(missing)

    assert :ok = Runtime.reconcile([stale])

    assert {:error, {:agent_definition_conflict, "zulu"}} =
             Runtime.reconcile([missing, current])

    assert Enum.map(Jido.list_agents(Jidoka.Jido), &elem(&1, 0)) == ["zulu"]
  end

  test "definition preparation preserves or resets an inactive checkpoint" do
    source = agent("counter", kind: :counter, activation: :lazy)
    preserved = agent("counter", kind: :counter, activation: :lazy, description: "Preserved")
    provision!(source)

    assert {:ok, %{"count" => 2}} =
             Runtime.call(source, counter_signal(), [])

    assert :ok = Runtime.hibernate(source, [])
    assert :ok = Runtime.prepare_definition(source, preserved, :preserve, [])
    assert :ok = Runtime.thaw(preserved, [])
    assert %{state: %{"count" => 2}} = Runtime.observe(preserved, [])

    assert :ok = Runtime.hibernate(preserved, [])

    reset =
      agent("counter",
        kind: :counter,
        activation: :lazy,
        description: "Reset",
        initial_state: %{"count" => 10}
      )

    assert :ok = Runtime.prepare_definition(preserved, reset, :reset, [])
    assert :ok = Runtime.thaw(reset, [])
    assert %{state: %{"count" => 10}} = Runtime.observe(reset, [])
  end

  test "invalid Agents and unavailable pools fail before mutation" do
    valid = agent("valid")
    malformed = %{valid | id: "changed"}
    disabled = disabled_agent("disabled")

    assert {:error, {:invalid_derived_agent, :expected_derived_agent}} =
             Runtime.reconcile([valid, %{"id" => "raw"}], [])

    assert {:error, {:invalid_derived_agent, _reason}} = Runtime.reconcile([malformed], [])

    assert {:error, {:invalid_derived_agent, {:agent_not_enabled, "disabled"}}} =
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
    counter = agent("slow-dispatch", kind: :counter)
    {:ok, live} = Jido.Agent.instantiate(counter.jido_definition, id: counter.id)
    start_fake_pool(SlowJido, live)

    assert {:error, {:indeterminate, :call_timeout}} =
             Runtime.dispatch(counter, counter_signal(), jido: SlowJido, timeout: 20)

    assert Process.alive?(self())
  end

  defp agent(id, opts \\ []) do
    kind = Keyword.get(opts, :kind, :greeter)
    activation = Keyword.get(opts, :activation, :lazy)
    description = Keyword.get(opts, :description)
    initial_state = Keyword.get(opts, :initial_state, %{})

    document =
      case kind do
        :greeter ->
          AgentDocuments.greeter(id, String.capitalize(id), initial_state)

        :counter ->
          AgentDocuments.counter(id, String.capitalize(id), initial_state)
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
    stored = StoredAgent.from_document(lowered.document, activation, DateTime.utc_now())
    {:ok, derived} = Lowerer.lower(%{stored | enabled: true})
    {:ok, runtime_input} = DerivedAgent.runtime_input(derived)
    runtime_input
  end

  defp disabled_agent(id) do
    {:ok, derived} = Lowerer.lower(AgentDocuments.greeter(id, String.capitalize(id)))
    {:ok, runtime_input} = DerivedAgent.runtime_input(derived)
    runtime_input
  end

  defp provision!(agent), do: assert(:ok = Runtime.provision(agent, []))

  defp counter_signal do
    Signal.new!("counter.increment", %{"amount" => 2}, source: "/test")
  end

  defp start_fake_pool(jido, state) do
    for {name, initial} <- [
          {jido, state},
          {Jido.Instance.Names.registry(jido), nil},
          {Jido.Instance.Names.agent_supervisor(jido), nil}
        ] do
      start_supervised!(%{
        id: name,
        start: {Elixir.Agent, :start_link, [fn -> initial end, [name: name]]}
      })
    end
  end
end
