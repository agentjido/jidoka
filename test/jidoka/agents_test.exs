defmodule Jidoka.AgentsTest do
  use ExUnit.Case, async: false

  alias Jidoka.Agents

  test "the library stores portable Agent documents" do
    assert {:ok, specs} = Jidoka.Adapters.AgentLibrary.Memory.list()

    for spec <- specs do
      json = Jason.encode!(spec.document)
      document = Jason.decode!(json)

      assert {:ok, definition} = Jidoka.Adapters.Jido.Catalog.decode(document)
      assert definition.module == Jido.Agent
      assert definition.id == nil
      assert definition.state == nil
    end
  end

  test "Alice, Bob, and Charlie have stable identities and live at the same time" do
    contracts = Agents.contracts()

    assert Enum.map(contracts, & &1.identity) == [:alice, :bob, :charlie]
    assert Enum.map(contracts, & &1.external_id) == ["alice", "bob", "charlie"]

    assert Enum.all?(contracts, fn contract ->
             Enum.map(contract.operations, & &1.signal_type) == ["agent.greet"]
           end)

    live_agents = Agents.live_agents()
    assert Enum.map(live_agents, &elem(&1, 0)) == [:alice, :bob, :charlie]

    assert live_agents
           |> Enum.map(&elem(&1, 1))
           |> Enum.uniq()
           |> length() == 3

    assert Enum.all?(live_agents, fn {_identity, pid} ->
             Jido.AgentServer.agent(pid).module == Jido.Agent
           end)
  end

  test "each live Agent keeps independent state" do
    before =
      Map.new(Agents.live_agents(), fn {identity, pid} ->
        {identity, Jido.AgentServer.agent(pid).state.handled_count}
      end)

    results =
      [:alice, :bob, :charlie]
      |> Task.async_stream(
        fn identity ->
          {identity, Agents.invoke(identity, "agent.greet", %{message: "hello"})}
        end,
        timeout: :infinity
      )
      |> Map.new(fn
        {:ok, {identity, {:ok, result}}} -> {identity, result}
      end)

    assert results.alice.state.last_response == "Alice heard: hello"
    assert results.bob.state.last_response == "Bob heard: hello"
    assert results.charlie.state.last_response == "Charlie heard: hello"

    for identity <- [:alice, :bob, :charlie] do
      assert results[identity].state.handled_count == before[identity] + 1
      assert results[identity].revision >= 1
    end
  end

  test "identity selects the Agent and the Agent owns Signal routing" do
    assert {:ok, :alice} = Agents.resolve_identity("alice")
    assert {:ok, :bob} = Agents.resolve_identity("bob")
    assert {:ok, :charlie} = Agents.resolve_identity("charlie")
    assert {:error, :agent_not_found} = Agents.resolve_identity("unknown")

    assert {:error, %Jido.Error.RoutingError{}} =
             Agents.invoke(:alice, "agent.internal", %{})

    assert {:error, :agent_not_found} =
             Agents.invoke(:unknown, "agent.greet", %{message: "hello"})
  end
end
