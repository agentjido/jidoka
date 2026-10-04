defmodule Jidoka.TopologyTest do
  use Jidoka.DataCase, async: false

  alias Jido.Topology.Runtime
  alias Jidoka.AgentLibrary

  test "the lazy topology starts with no member Agents" do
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

    assert {:error, :agent_not_found} =
             AgentLibrary.call("missing", "agent.greet", %{"message" => "hello"}, opts)
  end
end
