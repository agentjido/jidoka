defmodule Jidoka.TopologyTest do
  use ExUnit.Case, async: false

  test "the fixed topology is the only member identity source" do
    assert Jidoka.identities() == [:alice, :bob, :charlie]

    assert {:ok, :alice} = Jidoka.resolve_identity("alice")
    assert {:ok, :bob} = Jidoka.resolve_identity("bob")
    assert {:ok, :charlie} = Jidoka.resolve_identity("charlie")
    assert {:error, :agent_not_found} = Jidoka.resolve_identity("unknown")
  end

  test "Alice, Bob, and Charlie live at the same time" do
    assert :ok = Jidoka.await_ready()

    live_agents = live_agents()
    assert Enum.map(live_agents, &elem(&1, 0)) == [:alice, :bob, :charlie]

    assert live_agents
           |> Enum.map(&elem(&1, 1))
           |> Enum.uniq()
           |> length() == 3

    assert Enum.all?(live_agents, fn {_identity, server} ->
             Jido.AgentServer.agent(server).module == Jidoka.Topology.Member
           end)
  end

  test "one Controller owns the fixed topology and its director is separate" do
    controller = Jidoka.Topology.controller()
    assert is_pid(controller)
    assert :ok = Jidoka.await_ready()
    assert %{agents: 3, status: :ready} = Jidoka.topology_status()

    assert {:ok, director} = Jidoka.Topology.Director.process()
    assert is_pid(director)
    assert Jido.AgentServer.agent(director).module == Jidoka.Topology.Director

    for {identity, member} <- live_agents() do
      topology = Jido.AgentServer.agent(member).metadata["jido.topology"]
      assert topology.id == Jidoka.Topology.instance_id()
      assert topology.key == "agent/#{identity}"
    end

    before = Jido.AgentServer.agent(director).state.reconcile_requests
    assert {:ok, signal} = Jidoka.Topology.Director.reconcile_signal(%{})
    assert {:ok, committed} = Jido.AgentServer.call(director, signal)
    assert committed.state.reconcile_requests == before + 1
    assert :ok = Jidoka.await_ready()
  end

  test "each live Agent keeps independent state" do
    before =
      Map.new(live_agents(), fn {identity, server} ->
        snapshot = Jido.AgentServer.snapshot(server)
        {identity, {snapshot.agent.state.handled_count, snapshot.state_version}}
      end)

    results =
      [:alice, :bob, :charlie]
      |> Task.async_stream(
        fn identity ->
          {identity, Jidoka.call(identity, "agent.greet", %{message: "hello"})}
        end,
        timeout: :infinity
      )
      |> Map.new(fn
        {:ok, {identity, {:ok, agent}}} -> {identity, agent}
      end)

    assert results.alice.state.last_response == "Alice heard: hello"
    assert results.bob.state.last_response == "Bob heard: hello"
    assert results.charlie.state.last_response == "Charlie heard: hello"

    for identity <- [:alice, :bob, :charlie] do
      {handled_count, state_version} = before[identity]
      assert results[identity].state.handled_count == handled_count + 1

      server = member_process!(identity)
      assert Jido.AgentServer.snapshot(server).state_version > state_version
    end
  end

  test "the topology supervisor restarts a failed member" do
    assert :ok = Jidoka.await_ready()
    before = member_process!(:bob)
    monitor = Process.monitor(before)

    Process.exit(before, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^before, :killed}
    assert :ok = Jidoka.await_ready()

    after_restart = member_process!(:bob)
    assert after_restart != before
    assert Jido.AgentServer.agent(after_restart).module == Jidoka.Topology.Member
  end

  test "identity selects the Agent and the Agent owns Signal routing" do
    assert {:error, %Jido.Error.RoutingError{}} =
             Jidoka.call(:alice, "agent.internal", %{})

    assert {:error, :agent_not_found} =
             Jidoka.call(:unknown, "agent.greet", %{message: "hello"})
  end

  defp live_agents do
    Enum.map(Jidoka.identities(), fn identity -> {identity, member_process!(identity)} end)
  end

  defp member_process!(identity) do
    controller = Jidoka.Topology.controller()
    assert is_pid(controller)

    server = Jido.Topology.Controller.whereis_agent(controller, identity)
    assert is_pid(server)
    server
  end
end
