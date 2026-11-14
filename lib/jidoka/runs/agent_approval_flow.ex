defmodule Jidoka.Runs.AgentApprovalFlow do
  @moduledoc "Waits durably for one saved human decision about Agent work."

  use Jido.Flow, name: "jidoka_agent_approval"

  alias Jidoka.Runs.ApprovalOutcomeAction

  flow do
    selection "human_approval" do
      await "approved",
        event: "jidoka.runs.approval.approved",
        match: %{run_id: input(:run_id)}

      await "denied",
        event: "jidoka.runs.approval.denied",
        match: %{run_id: input(:run_id)}
    end

    step "publish_decision",
      action: ApprovalOutcomeAction,
      params: %{
        agent_id: input(:agent_id),
        request: input(:request),
        decision: result("human_approval")
      }

    output result("publish_decision")
  end
end
