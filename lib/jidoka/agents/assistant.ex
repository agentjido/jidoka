defmodule Jidoka.Agents.Assistant do
  @moduledoc "A small, static Jido AI Agent used to prove live model calls."

  use Jido.AI.Agent,
    name: "jidoka_assistant",
    description: "Answers one prompt with one short response."

  agent do
    schema Zoi.object(%{answer: Zoi.string() |> Zoi.default("")})

    ai :assistant do
      model "openai:gpt-4o-mini"
      instructions "Answer clearly in one short sentence."

      controls do
        timeout 120_000
        max_iterations 2
        max_model_calls 2
      end

      result into: :answer
    end
  end

  routes do
    signal_source "/jidoka/agents/assistant"

    route "jidoka.ai.ask", ai: :assistant, as: :answer
  end

  @impl Jido.Agent
  def checkpoint(agent, _context) do
    {:ok,
     %{
       id: agent.id,
       metadata: agent.metadata,
       state: agent.state,
       vsn: agent.vsn
     }}
  end

  @impl Jido.Agent
  def restore(%{id: id, metadata: metadata, state: state, vsn: vsn}, _context) do
    with {:ok, agent} <- new(id: id, state: state),
         do: {:ok, %{agent | metadata: metadata, vsn: vsn}}
  end
end
