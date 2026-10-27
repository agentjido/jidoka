defmodule Jidoka.Agents.React do
  @moduledoc """
  The trusted Agent module for JSON-authored ReAct examples.

  The stored Jido Authoring document can select validated ReAct defaults. The
  module supplies the stable Registry identity and state schema.
  """

  use Jido.AI.Agent,
    id: "jidoka/agents/react",
    vsn: 1,
    name: "jidoka_react",
    description: "A JSON-authored ReAct assistant."

  ai do
    reasoning Jido.AI.Reasoning.ReAct do
      instructions("Answer briefly and clearly.")
      model("openai:gpt-4o-mini")
    end
  end
end
