defmodule Jidoka.RuntimeAgentInputTest do
  use ExUnit.Case, async: true

  alias Jidoka.Agents.{DerivedAgent, Lowerer, StoredAgent}
  alias Jidoka.Runtime.AgentInput
  alias JidokaTest.AgentDocuments

  test "Agents converts a derived value to the Runtime-owned input contract" do
    {:ok, lowered} = Lowerer.lower(AgentDocuments.greeter("runtime-input", "Runtime Input"))
    stored = StoredAgent.from_document(lowered.document, :eager, DateTime.utc_now())
    {:ok, derived} = Lowerer.lower(%{stored | enabled: true})

    assert {:ok,
            %AgentInput{id: "runtime-input", enabled: true, activation: :eager} = runtime_input} =
             DerivedAgent.runtime_input(derived)

    assert :ok = AgentInput.validate(runtime_input)

    assert {:error, {:invalid_derived_agent, :invariant_mismatch}} =
             runtime_input
             |> Map.put(:id, "changed")
             |> AgentInput.validate()
  end
end
