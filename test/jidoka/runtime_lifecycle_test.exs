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

    assert {:ok, %{status: :dormant, stored: %{stream_version: 2}}} =
             Agents.create_and_enable(document)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Agents.call(id, "counter.increment", %{})

    assert {:ok, %{status: :hibernated, stored: %{stream_version: 2}}} =
             Agents.hibernate(id)

    assert {:ok, %{status: :running, runtime: %{state: %{"count" => 6}}}} =
             Agents.thaw(id)
  end

  test "disable removes a live Agent and enable can restore it" do
    id = "disable-enable"
    document = AgentDocuments.counter(id, "Counter", %{"count" => 4})

    assert {:ok, _agent} = Agents.create_and_enable(document)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Agents.call(id, "counter.increment", %{})

    assert {:ok, %{status: :saved, stored: %{enabled: false}}} = Agents.disable(id)
    assert [] = Jidoka.Jido.list_agents()

    assert {:ok, %{status: :hibernated, stored: %{enabled: true}}} = Agents.enable(id)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 8}}}} =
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
