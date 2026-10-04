defmodule Jidoka.DataDefinedAITest do
  use Jidoka.DataCase, async: false

  alias Jido.Topology.Runtime
  alias Jidoka.{AgentLibrary, AgentView, Capabilities}

  test "a data-defined AI Agent completes and restores a persisted request" do
    topology_id = "data-ai-test/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    mock =
      start_supervised!(
        {Jido.AI.Test.MockLLM,
         script: [%{reply: {:text, "ready"}}, %{reply: {:text, "restored"}}]}
      )

    context = %{ai: %{assistant: %{options: Jido.AI.Test.MockLLM.options(mock)}}}

    start_supervised!(child)

    assert {:ok,
            %AgentView{
              id: "alice-ai",
              source: :data_defined,
              status: :dormant,
              schema_id: "schemas/assistant/v1",
              operations: [
                %{
                  "kind" => "ai",
                  "signal_type" => "agent.ask",
                  "ai_profile_id" => "ai-profiles/assistant/v1",
                  "model_id" => "models/fast/v1"
                }
              ]
            }} =
             AgentLibrary.create(Capabilities.assistant_request("alice-ai", "Alice AI"), opts)

    assert {:ok, "ready"} =
             AgentLibrary.call(
               "alice-ai",
               "agent.ask",
               %{"query" => "Confirm that you are ready."},
               opts ++ [context: context, timeout: 30_000]
             )

    assert Runtime.whereis_member(Jidoka.Jido, topology_id, "alice-ai")
           |> Jido.AgentServer.agent()
           |> Map.fetch!(:state)
           |> Map.fetch!(:answer) == "ready"

    stop_supervised!({Runtime, topology_id})
    start_supervised!(child)

    assert {:ok, [%AgentView{id: "alice-ai", status: :dormant}]} = AgentLibrary.list(opts)
    assert :ok = Runtime.activate(Jidoka.Jido, topology_id, "alice-ai")
    assert :ok = Runtime.await_ready(Jidoka.Jido, topology_id, 30_000)

    restored = Runtime.whereis_member(Jidoka.Jido, topology_id, "alice-ai")
    assert Jido.AgentServer.agent(restored).state.answer == "ready"

    assert {:ok, "restored"} =
             AgentLibrary.call(
               "alice-ai",
               "agent.ask",
               %{"query" => "Confirm the restored Agent works."},
               opts ++ [context: context, timeout: 30_000]
             )
  end

  test "unknown AI capabilities cannot create atoms or change the topology" do
    unknown = "unknown_model_#{System.unique_integer([:positive])}"
    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end

    request = Capabilities.assistant_request("unsafe-ai", "Unsafe AI")
    [profile] = request["ai_profiles"]
    request = %{request | "ai_profiles" => [%{profile | "model_id" => unknown}]}

    assert {:error, {:unknown_capability, :model, ^unknown}} =
             Jidoka.AgentDefinition.new(request)

    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
  end
end
