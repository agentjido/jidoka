defmodule Jidoka.Runs.AgentReadinessFlow do
  @moduledoc "Creates one durable readiness snapshot for a saved Agent."

  use Jido.Flow, name: "jidoka_agent_readiness"

  alias Jidoka.Runs.AgentReadinessAction

  flow do
    step "inspect",
      action: AgentReadinessAction,
      params: %{agent_id: input(:agent_id), request: input(:request)}

    timer "durable_checkpoint", after_ms: 1
    output result("inspect")
  end
end
