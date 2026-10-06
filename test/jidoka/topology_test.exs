defmodule Jidoka.TopologyTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Topology.Runtime
  alias Jidoka.Actors

  test "the lazy topology starts with no member Actors" do
    topology_id = "empty-test/" <> Ecto.UUID.generate()
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy})
    assert :ok = Runtime.await_ready(Jidoka.Jido, topology_id)

    status = Runtime.status(Jidoka.Jido, topology_id)

    assert %{
             status: :ready,
             activation: :lazy,
             agents: 0,
             resources: 0
           } = status

    assert status.active_members + status.dormant_members == 0

    assert Runtime.director(Jidoka.Jido, topology_id) == nil

    assert {:error, :actor_not_found} =
             Actors.call("missing", "actor.greet", %{"message" => "hello"}, opts)
  end
end
