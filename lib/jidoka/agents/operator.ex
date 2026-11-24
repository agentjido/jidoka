defmodule Jidoka.Agents.Operator do
  @moduledoc false

  use Jido.Agent,
    id: "jidoka/agents/operator",
    name: "Operator",
    description: "The built-in Agent for this Jidoka.",
    plugins: [Jido.AI.Agent.Plugin]

  import Jido.AI.Agent.Plugin, only: [ai: 1, reasoning: 1]

  routes do
    signal_source "/jidoka/agents/operator"
  end

  ai do
    reasoning Jido.AI.Reasoning.ReAct
  end

  def catalog_entry, do: %{id: "jidoka/agents/operator", vsn: 1, target: __MODULE__}

  def document?(document) do
    get_in(document, ["definition", "definition", "module"]) ==
      %{"id" => "jidoka/agents/operator", "vsn" => 1}
  end
end
