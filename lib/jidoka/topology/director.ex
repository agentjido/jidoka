defmodule Jidoka.Topology.Director do
  @moduledoc """
  The control-plane Agent for the fixed Jidoka topology.

  The director receives best-effort lifecycle Signals and owns repair policy.
  The Topology Controller remains the source of truth for runtime status.
  """

  use Jido.Agent, name: "jidoka_topology_director"

  @id "jidoka/director"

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

  @doc "Returns the stable Ref for the application-owned director Agent."
  @spec ref() :: Jido.Agent.Ref.t()
  def ref do
    Jido.Agent.Ref.new!(
      namespace: Jidoka.Jido.__jido_namespace__(),
      id: @id
    )
  end

  @doc "Returns the running director Agent or a not-found error."
  @spec process() :: {:ok, pid()} | {:error, term()}
  def process, do: Jidoka.Jido.resolve_agent(ref())
end
