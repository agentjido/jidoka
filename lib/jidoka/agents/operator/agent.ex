defmodule Jidoka.Agents.Operator do
  @moduledoc """
  Defines The Operator, Jidoka's built-in Agent.

  Add Actions or Flows in the AI tools block and register each target in
  the trusted Agent catalog. Setup supplies the display name and model.
  """

  alias Jidoka.Agents.Operator.{InspectSystem, Memory, Reasoning, Recall, Remember, Workspace}

  use Jido.Agent,
    id: "jidoka/agents/operator",
    name: "The Operator",
    description: "The built-in Agent for this Jidoka.",
    plugins: [Jido.AI.Agent.Plugin, Memory, Workspace]

  import Jido.AI.Agent.Plugin, only: [ai: 1, reasoning: 2, tools: 1]

  routes do
    signal_source "/jidoka/agents/operator"
  end

  realms do
    realm(:default, profile: :files)
  end

  ai do
    reasoning Reasoning do
      instructions "You are The Operator, the built-in Agent for this Jidoka. Answer clearly and use available tools when they help. Save a note only when the user asks you to remember it. Use the note key to recall it later."
    end

    tools do
      action Jidoka.Agents.Actions.ReadChatHistory
      action Remember
      action Recall
      action InspectSystem
    end
  end

  def catalog_entry, do: %{id: "jidoka/agents/operator", vsn: 1, target: __MODULE__}

  def document?(document) do
    get_in(document, ["definition", "definition", "module"]) ==
      %{"id" => "jidoka/agents/operator", "vsn" => 1}
  end
end
