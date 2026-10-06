defmodule Jidoka.PersistenceTest do
  use Jidoka.DataCase, async: false

  alias Jido.Persistence.Store
  alias Jido.Topology.{Controller, Runtime}

  test "the Jido instance stores durable bytes through the selected Repo" do
    repo = Jidoka.Data.repo()

    assert {Jido.Persistence.Ecto, repo: ^repo} =
             persistence = Jidoka.Jido.__jido_persistence__()

    assert {:ok, ^persistence} = Store.open(persistence)

    key = "test:" <> Ecto.UUID.generate()
    assert {:error, :not_found} = Store.read(persistence, key)
    assert :ok = Store.compare_and_swap(persistence, key, :not_found, "first")
    assert {:ok, "first", "first"} = Store.read(persistence, key)
    assert :ok = Store.compare_and_swap(persistence, key, "first", "second")
    assert {:ok, "second", "second"} = Store.read(persistence, key)
  end

  test "a Topology target update is durable" do
    id = "test/" <> Ecto.UUID.generate()

    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: id, activation: :lazy})

    assert :ok = Runtime.await_ready(Jidoka.Jido, id)
    controller = Runtime.controller(Jidoka.Jido, id)
    assert is_pid(controller)

    assert :ok = Controller.update(controller, Jidoka.Topology.new!(id: id))
    assert %{target_revision: 1} = Runtime.status(Jidoka.Jido, id)
    assert Repo.aggregate(Jido.Persistence.Ecto.Record, :count) == 1
  end
end
