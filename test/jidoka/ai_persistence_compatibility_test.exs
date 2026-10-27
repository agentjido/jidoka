defmodule Jidoka.AIPersistenceCompatibilityTest.Agent do
  use Jido.AI.Agent,
    id: "jidoka/tests/ai-persistence-agent",
    vsn: 1,
    name: "jidoka_ai_persistence_agent"

  ai do
    reasoning Jido.AI.Reasoning.ReAct
  end
end

defmodule Jidoka.AIPersistenceCompatibilityTest do
  use ExUnit.Case, async: false

  alias Jidoka.AIPersistenceCompatibilityTest.Agent

  test "the current AI Agent definition survives authoring and pool persistence" do
    suffix = System.unique_integer([:positive])
    jido = :"jidoka_ai_compatibility_#{suffix}"
    store = {Jido.Persistence.ETS, table: :"jidoka_ai_compatibility_store_#{suffix}"}
    id = "ai-worker"
    registry = registry()

    assert {:ok, json} =
             Jido.Authoring.encode_json(Agent.definition(),
               registry: registry,
               codec: Jido.Agent.Codec
             )

    assert {:ok, definition} =
             Jido.Authoring.decode_json(json,
               registry: registry,
               codec: Jido.Agent.Codec
             )

    assert definition == Agent.definition()
    assert [%{handler: %{kind: :flow, target: Jido.AI.Reasoning.ReAct}}] = definition.routes

    start_supervised!(
      {Jido, name: jido, namespace: "jidoka/ai-compatibility/#{suffix}", persistence: store}
    )

    assert {:ok, ref} = Jido.agent_ref(jido, id)

    assert {:ok, pid} =
             Jido.start_agent_ref(jido, ref, definition,
               persistence: :inherit,
               persistence_mode: :create
             )

    assert :ok = Jido.AgentServer.await_ready(pid)
    initial = Jido.agent(jido, ref)

    assert :ok = Jido.hibernate_ref(jido, ref)
    assert {:error, :not_found} = Jido.resolve_agent(jido, ref)

    assert {:ok, pid} =
             Jido.start_agent_ref(jido, ref, definition,
               persistence: :inherit,
               persistence_mode: :restore
             )

    assert :ok = Jido.AgentServer.await_ready(pid)
    assert Jido.agent(jido, ref) == initial
  end

  defp registry do
    Jido.Authoring.Registry.new!(%{
      {"jidoka/tests/ai-persistence-agent", 1} => {:agent, Agent},
      {"jido.ai/agent", 1} => {:extension, Jido.AI.Agent.Extension},
      {"jido.ai/reasoning/react", 1} => {:flow, Jido.AI.Reasoning.ReAct},
      {"jidoka/tests/schemas/ai-persistence-agent-state", 1} =>
        {:schema, Agent.definition().schema}
    })
  end
end
