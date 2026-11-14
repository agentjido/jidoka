defmodule Jidoka.RuntimeLifecycleTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Agents
  alias Jidoka.Runtime
  alias JidokaTest.AgentDocuments

  setup do
    :ok = Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Runtime.reconcile([])
    end)

    :ok
  end

  test "public hibernate and thaw preserve Agent state without product events" do
    id = "counter"
    document = AgentDocuments.counter(id, "Counter", %{"count" => 4})

    assert {:ok, %{status: :hibernated, stored: %{stream_version: 2}}} =
             Agents.create_and_enable(document)

    assert {:ok, %{"count" => 6}} =
             Agents.call(id, "counter.increment", %{})

    assert {:ok, %{status: :hibernated, stored: %{stream_version: 2}}} =
             Agents.hibernate(id)

    assert {:ok, %{status: :running, runtime: %{state: %{"count" => 6}}}} =
             Agents.thaw(id)
  end

  test "Hibernate preserves an initial checkpoint before the first call" do
    id = "never-called"

    assert {:ok, _agent} =
             Agents.create_and_enable(AgentDocuments.counter(id, "Initial", %{"count" => 9}))

    assert {:ok, %{status: :running}} = Agents.thaw(id)
    {:ok, address} = Jido.agent_address(Jidoka.Jido, id)
    {:ok, pid} = Jido.resolve_agent(Jidoka.Jido, address)
    monitor = Process.monitor(pid)

    assert {:ok, %{status: :hibernated}} = Agents.hibernate(id)
    assert_receive {:DOWN, ^monitor, :process, ^pid, :shutdown}
    assert {:ok, %{runtime: %{state: %{"count" => 9}}}} = Agents.thaw(id)
  end

  test "a rejected input does not replace the last committed checkpoint" do
    id = "failed-input"

    assert {:ok, _agent} =
             Agents.create_and_enable(AgentDocuments.counter(id, "Failure", %{"count" => 4}))

    assert {:ok, %{"count" => 6}} = Agents.call(id, "counter.increment", %{})
    assert {:error, _reason} = Agents.call(id, "counter.increment", %{"amount" => "invalid"})
    assert {:ok, %{status: :hibernated}} = Agents.hibernate(id)
    assert {:ok, %{runtime: %{state: %{"count" => 6}}}} = Agents.thaw(id)
  end

  test "disable removes a live Agent and enable can restore it" do
    id = "disable-enable"
    document = AgentDocuments.counter(id, "Counter", %{"count" => 4})

    assert {:ok, _agent} = Agents.create_and_enable(document)

    assert {:ok, %{"count" => 6}} =
             Agents.call(id, "counter.increment", %{})

    assert {:ok, %{status: :saved, stored: %{enabled: false}}} = Agents.disable(id)
    assert [] = Jido.list_agents(Jidoka.Jido)

    assert {:ok, %{status: :hibernated, stored: %{enabled: true}}} = Agents.enable(id)

    assert {:ok, %{"count" => 8}} =
             Agents.call(id, "counter.increment", %{})
  end

  test "lifecycle commands reject missing and disabled Agents" do
    assert {:error, :agent_not_found} = Agents.hibernate("missing")
    assert {:error, :agent_not_found} = Agents.thaw("missing")

    assert {:ok, _agent} = Agents.create(AgentDocuments.greeter("disabled", "Disabled"))
    assert {:error, :agent_must_be_enabled} = Agents.hibernate("disabled")
    assert {:error, :agent_must_be_enabled} = Agents.thaw("disabled")
  end
end
