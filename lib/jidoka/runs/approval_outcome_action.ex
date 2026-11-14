defmodule Jidoka.Runs.ApprovalOutcomeAction do
  @moduledoc false

  use Jido.Action, name: "jidoka_agent_approval_outcome"

  @impl true
  def run(%{agent_id: agent_id, request: request, decision: decision}, _context) do
    {:ok,
     %{
       "agent_id" => agent_id,
       "status" => decision.selected,
       "request" => request,
       "decision_key" => decision.value.decision_key,
       "evidence" => decision.value.evidence
     }}
  end
end
