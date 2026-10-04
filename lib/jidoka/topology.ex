defmodule Jidoka.Topology do
  @moduledoc """
  The combined director Agent and fixed Jidoka topology definition.

  The director owns policy in an application-owned AgentServer. The Topology
  Controller owns member lifecycle in a separate supervision tree.
  """

  use Jido.Topology, name: "jidoka_topology"

  @instance_id "jidoka"
  @director_id "jidoka/director"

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
  end

  @doc "Returns the stable identity of the one Jidoka topology instance."
  @spec instance_id() :: String.t()
  def instance_id, do: @instance_id

  @doc "Returns the fixed topology instance."
  @spec instance() :: Jido.Topology.Instance.t()
  def instance, do: new!(id: @instance_id)

  @doc "Returns the trusted member identities declared by this topology."
  @spec member_identities() :: [atom()]
  def member_identities do
    __topology_config__().agents
    |> Enum.map(& &1.key)
    |> Enum.sort()
  end

  @doc "Returns the running Topology Controller or nil."
  @spec controller() :: pid() | nil
  def controller do
    Jido.Topology.Controller.whereis(Jidoka.Jido, @instance_id)
  end

  @doc "Returns the stable Ref for the application-owned director Agent."
  @spec director_ref() :: Jido.Agent.Ref.t()
  def director_ref do
    Jido.Agent.Ref.new!(
      namespace: Jidoka.Jido.__jido_namespace__(),
      id: @director_id
    )
  end

  @doc "Returns the running director Agent or a not-found error."
  @spec director() :: {:ok, pid()} | {:error, term()}
  def director, do: Jidoka.Jido.resolve_agent(director_ref())
end
