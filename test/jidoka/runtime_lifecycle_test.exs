defmodule Jidoka.RuntimeLifecycleTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors
  alias Jidoka.Runtime
  alias JidokaTest.ActorDocuments

  setup do
    :ok = Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Runtime.reconcile([])
    end)

    :ok
  end

  test "public hibernate and thaw preserve Actor state without product events" do
    id = "counter"
    document = ActorDocuments.counter(id, "Counter", %{"count" => 4})

    assert {:ok, %{status: :dormant, stored: %{stream_version: 2}}} =
             Actors.create_and_enable(document)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Actors.call(id, "counter.increment", %{})

    assert {:ok, %{status: :hibernated, stored: %{stream_version: 2}}} =
             Actors.hibernate(id)

    assert {:ok, %{status: :running, runtime: %{state: %{"count" => 6}}}} =
             Actors.thaw(id)
  end

  test "disable removes a live Actor and enable can restore it" do
    id = "disable-enable"
    document = ActorDocuments.counter(id, "Counter", %{"count" => 4})

    assert {:ok, _actor} = Actors.create_and_enable(document)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Actors.call(id, "counter.increment", %{})

    assert {:ok, %{status: :saved, stored: %{enabled: false}}} = Actors.disable(id)
    assert [] = Jidoka.Jido.list_agents()

    assert {:ok, %{status: :hibernated, stored: %{enabled: true}}} = Actors.enable(id)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 8}}}} =
             Actors.call(id, "counter.increment", %{})
  end

  test "lifecycle commands reject missing and disabled Actors" do
    assert {:error, :actor_not_found} = Actors.hibernate("missing")
    assert {:error, :actor_not_found} = Actors.thaw("missing")

    assert {:ok, _actor} = Actors.create(ActorDocuments.greeter("disabled", "Disabled"))
    assert {:error, :actor_must_be_enabled} = Actors.hibernate("disabled")
    assert {:error, :actor_must_be_enabled} = Actors.thaw("disabled")
  end
end
