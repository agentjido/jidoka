defmodule JidokaTest.Load.ReActAgent do
  @moduledoc false

  use Jido.Agent, name: "load_react", plugins: [Jido.AI.Agent.Plugin]

  import Jido.AI.Agent.Plugin, only: [ai: 1, reasoning: 2, tools: 1]

  routes do
    signal_source("/load/react")
  end

  ai do
    reasoning Jido.AI.Reasoning.ReAct do
      model("openai:gpt-5-mini")
    end

    tools do
      action(JidokaTest.Load.ToolAction)
    end
  end
end
