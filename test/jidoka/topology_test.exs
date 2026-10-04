defmodule Jidoka.TopologyTest do
  use ExUnit.Case, async: false

  alias Jido.Topology.Runtime

  test "the lazy topology starts with no member Agents" do
    assert :ok = Runtime.await_ready(Jidoka.Jido, Jidoka.Topology.instance_id())

    assert %{
             status: :ready,
             activation: :lazy,
             active_members: 0,
             dormant_members: 0,
             agents: 0,
             resources: 0
           } = Runtime.status(Jidoka.Jido, Jidoka.Topology.instance_id())

    assert Runtime.director(Jidoka.Jido, Jidoka.Topology.instance_id()) == nil

    assert {:error, :agent_not_found} =
             Jidoka.call("missing", "agent.greet", %{"message" => "hello"})
  end
end
