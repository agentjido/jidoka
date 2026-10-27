defmodule Jidoka.PersistenceTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Persistence.Store
  alias Jidoka.Actors.{Lowerer, StoredActor}
  alias Jidoka.Runtime
  alias JidokaTest.ActorDocuments

  setup do
    :ok = Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Runtime.reconcile([])
    end)

    :ok
  end

  test "the Jido instance stores durable bytes through the selected Repo" do
    assert {AshJido.Persistence.Adapter, resource: Jidoka.Storage.JidoStore} =
             persistence = Jidoka.Jido.__jido_persistence__()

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
    {:ok, lowered} = Lowerer.lower(ActorDocuments.counter("counter", "Counter"))
    stored = StoredActor.from_document(lowered.document, :lazy, DateTime.utc_now())
    {:ok, actor} = Lowerer.lower(%{stored | enabled: true})

    signal = Jido.Signal.new!("counter.increment", %{"amount" => 2}, source: "/test")

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 2}}}} =
             Runtime.call(actor, signal, [])

    assert :ok = Runtime.hibernate(actor, [])
    assert {:ok, records} = Jidoka.Storage.checkpoint_records()
    assert length(records) == 1
  end
end
