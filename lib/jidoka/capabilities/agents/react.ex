defmodule Jidoka.Capabilities.Agents.React do
  @moduledoc """
  The trusted Agent module for JSON-authored ReAct examples.

  The stored Jido Authoring document can select validated ReAct defaults. The
  module supplies the stable Catalog identity and state schema.
  """

  use Jido.AI.Agent,
    name: "jidoka_react",
    description: "A JSON-authored ReAct assistant.",
    id: "jidoka/agents/react",
    vsn: 1

  ai do
    reasoning Jido.AI.Reasoning.ReAct do
      instructions("Answer briefly and clearly.")
      model("openai:gpt-6.1-sol")
    end

    tools do
      action Jidoka.Capabilities.Actions.Add
      action Jidoka.Capabilities.Actions.Multiply
    end
  end
end
