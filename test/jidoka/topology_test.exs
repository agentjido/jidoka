defmodule Jidoka.TopologyTest do
  use ExUnit.Case, async: false

  alias Jido.Topology.Runtime

  test "the lazy topology owns one static AI Agent" do
    assert :ok = Runtime.await_ready(Jidoka.Jido, Jidoka.Topology.instance_id())

    status = Runtime.status(Jidoka.Jido, Jidoka.Topology.instance_id())

    assert %{
             status: :ready,
             activation: :lazy,
             agents: 1,
             resources: 0
           } = status

    assert status.active_members + status.dormant_members == 1
    assert %{assistant: %Jido.AI.Profile{}} = Jidoka.Agents.Assistant.ai_profiles()

    assert Runtime.director(Jidoka.Jido, Jidoka.Topology.instance_id()) == nil

    assert {:error, :agent_not_found} =
             Jidoka.call("missing", "agent.greet", %{"message" => "hello"})
  end
end
