defmodule Jidoka.Topology do
  @moduledoc """
  The combined director Agent and lazy Jidoka topology definition.

  The generated Topology runtime starts the director and an idle Controller.
  It activates members and their dependencies on demand.
  """

  use Jido.Topology, name: "jidoka_topology"

  @instance_id "jidoka"

  agent do
    schema(
      Zoi.object(%{
        lifecycle_events: Zoi.list(Zoi.string()) |> Zoi.default([]),
        reconcile_requests: Zoi.integer() |> Zoi.min(0) |> Zoi.default(0)
      })
    )
  end

  routes do
    signal_source("/jidoka/topology/director")

    route("jidoka.topology.reconcile", Jidoka.Topology.Actions.Reconcile, as: :reconcile)

    route "jido.topology.lifecycle.**" do
      action _input, context: context do
        {:ok,
         %{
           context.agent_state
           | lifecycle_events: context.agent_state.lifecycle_events ++ [context.signal.type]
         }}
      end
    end
  end

  topology do
    agents do
      agent :alice, Jidoka.Topology.Member do
        initial_state(%{display_name: "Alice"})
      end

      agent :bob, Jidoka.Topology.Member do
        initial_state(%{display_name: "Bob"})
      end

      agent :charlie, Jidoka.Topology.Member do
        initial_state(%{display_name: "Charlie"})
      end
    end

    resources do
      bus(:signals)
    end

    connections do
      subscribe(:alice, to: :signals, path: "agent.greet")
      subscribe(:bob, to: :signals, path: "agent.greet")
      subscribe(:charlie, to: :signals, path: "agent.greet")
    end
  end

  @doc "Returns the stable identity of the one Jidoka topology instance."
  @spec instance_id() :: String.t()
  def instance_id, do: @instance_id

  @doc "Returns the trusted member identities declared by this topology."
  @spec member_identities() :: [atom()]
  def member_identities do
    __topology_config__().agents
    |> Enum.map(& &1.key)
    |> Enum.sort()
  end

  @doc "Returns the trusted key of the topology-owned local Signal Bus."
  @spec signal_bus_key() :: atom()
  def signal_bus_key, do: :signals
end
