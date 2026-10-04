defmodule Jidoka.TopologyTest do
  use ExUnit.Case, async: false

  alias Jido.Topology.Runtime

  test "the fixed topology declares its member identities" do
    assert Jidoka.Topology.member_identities() == [:alice, :bob, :charlie]
  end

  test "the lazy topology starts its director and activates members on demand" do
    assert :ok = Runtime.await_ready(Jidoka.Jido, Jidoka.Topology.instance_id())

    assert %{
             status: :ready,
             activation: :lazy,
             active_members: 0,
             dormant_members: 3
           } = Runtime.status(Jidoka.Jido, Jidoka.Topology.instance_id())

    director = Runtime.director(Jidoka.Jido, Jidoka.Topology.instance_id())
    assert is_pid(director)
    assert Jido.AgentServer.agent(director).module == Jidoka.Topology

    for identity <- Jidoka.Topology.member_identities() do
      assert Runtime.whereis_member(Jidoka.Jido, Jidoka.Topology.instance_id(), identity) == nil
    end

    assert {:ok, alice} = Jidoka.call(:alice, "agent.greet", %{message: "hello"})
    assert alice.state.last_response == "Alice heard: hello"

    alice_server = member_process!(:alice)
    assert Runtime.whereis_member(Jidoka.Jido, Jidoka.Topology.instance_id(), :bob) == nil
    assert Runtime.whereis_member(Jidoka.Jido, Jidoka.Topology.instance_id(), :charlie) == nil

    assert %{
             active_members: 1,
             dormant_members: 2
           } = Runtime.status(Jidoka.Jido, Jidoka.Topology.instance_id())

    assert {:ok, alice} = Jidoka.call(:alice, "agent.greet", %{message: "again"})
    assert alice.state.last_response == "Alice heard: again"
    assert member_process!(:alice) == alice_server

    assert {:ok, signal} =
             Jido.Signal.new("agent.greet", %{message: "hello from the bus"},
               source: "/jidoka/bus"
             )

    assert {:ok, [_record]} =
             Runtime.publish(
               Jidoka.Jido,
               Jidoka.Topology.instance_id(),
               Jidoka.Topology.signal_bus_key(),
               [signal]
             )

    assert_eventually(fn ->
      state = Jido.AgentServer.agent(alice_server).state
      state.last_response == "Alice heard: hello from the bus"
    end)

    assert Runtime.whereis_member(Jidoka.Jido, Jidoka.Topology.instance_id(), :bob) == nil
    assert Runtime.whereis_member(Jidoka.Jido, Jidoka.Topology.instance_id(), :charlie) == nil

    assert %{
             active_members: 1,
             dormant_members: 2
           } = Runtime.status(Jidoka.Jido, Jidoka.Topology.instance_id())

    assert {:ok, bob} = Jidoka.call(:bob, "agent.greet", %{message: "hello"})
    assert bob.state.last_response == "Bob heard: hello"

    bob_before = member_process!(:bob)
    monitor = Process.monitor(bob_before)
    Process.exit(bob_before, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^bob_before, :killed}

    assert_eventually(fn ->
      case Runtime.whereis_member(Jidoka.Jido, Jidoka.Topology.instance_id(), :bob) do
        bob_after when is_pid(bob_after) -> bob_after != bob_before
        nil -> false
      end
    end)

    assert {:error, %Jido.Error.RoutingError{}} =
             Jidoka.call(:alice, "agent.internal", %{})

    assert {:error, :unknown_member} =
             Jidoka.call(:unknown, "agent.greet", %{message: "hello"})
  end

  defp member_process!(identity) do
    server =
      Runtime.whereis_member(
        Jidoka.Jido,
        Jidoka.Topology.instance_id(),
        identity
      )

    assert is_pid(server)
    server
  end

  defp assert_eventually(assertion, attempts \\ 100)

  defp assert_eventually(assertion, attempts) when attempts > 0 do
    if assertion.() do
      :ok
    else
      token = make_ref()
      Process.send_after(self(), {:retry_assertion, token}, 10)
      assert_receive {:retry_assertion, ^token}, 100
      assert_eventually(assertion, attempts - 1)
    end
  end

  defp assert_eventually(_assertion, 0), do: flunk("condition did not become true")
end
