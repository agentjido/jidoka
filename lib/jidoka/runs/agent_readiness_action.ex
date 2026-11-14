defmodule Jidoka.Runs.AgentReadinessAction do
  @moduledoc false

  use Jido.Action,
    name: "jidoka_agent_readiness_snapshot",
    schema:
      Jido.Joi.object(%{
        agent_id: Jido.Joi.string() |> Jido.Joi.min(1),
        request: Jido.Joi.map()
      })

  alias Jidoka.Agents

  @impl true
  def run(%{agent_id: agent_id, request: request}, _context) do
    case Agents.get(agent_id) do
      {:ok, agent} ->
        {:ok,
         %{
           "agent_id" => agent.id,
           "name" => agent.name,
           "status" => Atom.to_string(agent.status),
           "desired_state" => if(agent.stored.enabled, do: "enabled", else: "disabled"),
           "activation" => Atom.to_string(agent.stored.activation),
           "definition_version" => agent.stored.definition_version,
           "provisioning_status" => Atom.to_string(agent.stored.provisioning_status),
           "request" => request
         }}

      {:error, reason} ->
        {:error,
         Jido.Error.execution_error("Agent readiness snapshot failed", %{
           agent_id: agent_id,
           reason: reason
         })}
    end
  end
end
