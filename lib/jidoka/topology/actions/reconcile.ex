defmodule Jidoka.Topology.Actions.Reconcile do
  @moduledoc "Requests one repair pass from the fixed Topology Controller."

  use Jido.Action,
    name: "reconcile_jidoka_topology",
    description: "Requests one reconciliation pass for the fixed Jidoka topology."

  @impl Jido.Action
  def run(_input, %{agent_state: state}) do
    case Jido.Topology.Runtime.controller(Jidoka.Jido, Jidoka.Topology.instance_id()) do
      controller when is_pid(controller) ->
        with :ok <- Jido.Topology.Controller.reconcile(controller) do
          {:ok, %{state | reconcile_requests: state.reconcile_requests + 1}}
        end

      nil ->
        {:error, :topology_not_running}
    end
  end
end
