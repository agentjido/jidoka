defmodule Jidoka.PersistenceTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Persistence.Store
  alias Jidoka.Agents.{DerivedAgent, Lowerer, StoredAgent}
  alias Jidoka.Runtime
  alias JidokaTest.AgentDocuments

  setup do
    :ok = Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Runtime.reconcile([])
    end)

    :ok
  end

  test "the Jido instance stores durable bytes through the selected Repo" do
    assert %Jido.Persistence.Config{
             store:
               {AshJido.Persistence.Adapter, resource: Jidoka.Storage.Checkpoints.Record} =
                 persistence
           } =
             Jidoka.Jido.__jido_persistence__()

    assert {:ok, ^persistence} = Store.open(persistence)

    key = "test:" <> Ecto.UUID.generate()
    assert {:error, :not_found} = Store.read(persistence, key)
    assert :ok = Store.compare_and_swap(persistence, key, :not_found, "first")
    assert {:ok, "first", {:token, first_token}} = Store.read(persistence, key)
    assert is_binary(first_token)
    assert :ok = Store.compare_and_swap(persistence, key, {:token, first_token}, "second")
    assert {:ok, "second", {:token, second_token}} = Store.read(persistence, key)
    assert second_token != first_token
  end

  test "an Agent pool checkpoint is durable" do
    {:ok, lowered} = Lowerer.lower(AgentDocuments.counter("counter", "Counter"))
    stored = StoredAgent.from_document(lowered.document, :lazy, DateTime.utc_now())
    {:ok, derived} = Lowerer.lower(%{stored | enabled: true})
    {:ok, agent} = DerivedAgent.runtime_input(derived)

    signal = Jido.Signal.new!("counter.increment", %{"amount" => 2}, source: "/test")

    assert :ok = Runtime.provision(agent, [])

    assert {:ok, %{"count" => 2}} =
             Runtime.call(agent, signal, [])

    assert :ok = Runtime.hibernate(agent, [])
    assert {:ok, records} = Jidoka.Storage.checkpoint_records()
    {:ok, address} = Jido.agent_address(Jidoka.Jido, agent.id)
    key = Jido.Persistence.agent_key(address)
    assert Enum.any?(records, &(&1.key == key and is_binary(&1.value)))

    assert {:ok, %{state: %{data: %{"count" => 2}}}, _revision} =
             Jido.Persistence.load_agent_with_revision(
               Jidoka.Jido,
               agent.jido_definition.module,
               agent.id
             )
  end
end
