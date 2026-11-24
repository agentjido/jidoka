defmodule JidokaTest.Agents.AISessionAgent do
  @moduledoc false

  use Jido.Agent,
    name: "ai_session",
    description: "Uses ReAct to reply to messages in a caller-owned Session.",
    plugins: [Jido.AI.Agent.Plugin]

  import Jido.AI.Agent.Plugin, only: [ai: 1, reasoning: 2]

  routes do
    signal_source "/fixture/ai-session"
  end

  ai do
    reasoning Jido.AI.Reasoning.ReAct do
      model "openai:gpt-5-mini"
    end
  end
end
