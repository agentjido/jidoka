defmodule Jidoka.Agents.LowererTest do
  use ExUnit.Case, async: true

  alias Jidoka.Agents.{DerivedAgent, Lowerer, StoredAgent}
  alias Jidoka.Capabilities.Agents.{Greeter, React}
  alias JidokaTest.AgentDocuments

  test "a version 1 Authoring document lowers into trusted Jido data" do
    document = AgentDocuments.greeter("greeter", "Greeter")

    refute Map.has_key?(document["definition"]["definition"], "topology")
    assert {:ok, agent} = Lowerer.lower(document)
    assert agent.document == document
    assert agent.id == "greeter"
    assert agent.jido_definition.module == Greeter
    assert agent.initial_state.data["label"] == "Greeter"

    assert [%{path: "agent.greet", handler: %{target: Jidoka.Capabilities.Actions.Greet}}] =
             agent.jido_definition.routes

    assert [%{"kind" => "action", "target_id" => "actions/greet/v1"}] =
             DerivedAgent.operations(agent)
  end

  test "the ReAct example resolves its extension and derived route" do
    assert {:ok, document} =
             Jidoka.Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: "jido",
               name: "Jido"
             })

    assert {:ok, agent} = Lowerer.lower(document)
    assert agent.jido_definition.module == React

    assert [%{path: "jido.ai.request", handler: %{target: Jido.AI.Reasoning.ReAct}}] =
             agent.jido_definition.routes

    assert [operation] = DerivedAgent.operations(agent)
    assert operation["kind"] == "flow"
    assert operation["target_id"] == "jido.ai/reasoning/react"
  end

  test "caller activation changes intent but a new document stays disabled" do
    assert {:ok, agent} =
             "eager"
             |> AgentDocuments.greeter("Eager")
             |> Lowerer.lower(activation: :eager)

    assert agent.activation == :eager
    refute agent.enabled
  end

  test "the canonical document survives a JSON round trip" do
    document = AgentDocuments.counter("counter", "Counter", %{"count" => 4})
    restored = document |> Jason.encode!() |> Jason.decode!()

    assert {:ok, lowering} = Lowerer.lower(restored)
    assert lowering.document == document
    assert lowering.initial_state.data["count"] == 4
  end

  test "a stored Agent re-derives the same trusted values" do
    assert {:ok, original} =
             "counter"
             |> AgentDocuments.counter("Counter", %{"count" => 4})
             |> Lowerer.lower(activation: :eager)

    stored = StoredAgent.from_document(original.document, :eager, DateTime.utc_now())
    assert {:ok, restored} = Lowerer.lower(stored)

    assert restored.document === original.document
    assert restored.contract === original.contract
    assert restored.jido_definition === original.jido_definition
    assert restored.initial_state === original.initial_state
    assert restored.enabled === stored.enabled
    assert restored.activation === original.activation
  end

  test "unknown executable references are rejected without creating atoms" do
    unknown = "jidoka/actions/missing-#{System.unique_integer([:positive])}"

    document =
      AgentDocuments.greeter("unknown", "Unknown")
      |> put_in(
        [
          "definition",
          "definition",
          "routes",
          Access.at(0),
          "handler",
          "target",
          "id"
        ],
        unknown
      )

    assert {:error, _reason} = Lowerer.lower(document)
    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
  end

  test "the outer initial state must match the authored Agent definition" do
    document =
      AgentDocuments.greeter("mismatch", "Mismatch")
      |> put_in(["initial_state", "data", "label"], "Different")

    assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(document)
  end

  test "only the version 1 Agent envelope is accepted" do
    document = Map.put(AgentDocuments.greeter("version", "Version"), "version", 2)
    assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(document)
  end

  test "unknown envelope fields are rejected" do
    document = Map.put(AgentDocuments.greeter("field", "Field"), "routes", [])

    assert {:error, %Jido.Error.ValidationError{details: %{fields: ["routes"]}}} =
             Lowerer.lower(document)
  end

  test "Agent topology is not part of the Jidoka Authoring document" do
    document = AgentDocuments.greeter("topology", "Topology")

    with_topology =
      put_in(
        document,
        ["definition", "definition", "topology"],
        %{"agents" => [], "connections" => []}
      )

    assert {:error, :agent_topology_not_supported} = Lowerer.lower(with_topology)
  end

  test "every public value must be JSON data" do
    document = Map.put(AgentDocuments.greeter("tuple", "Tuple"), "bad", {:not, "json"})
    assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(document)
  end

  test "structural validation rejects altered trusted data" do
    assert {:ok, agent} = Lowerer.lower(AgentDocuments.greeter("altered", "Altered"))
    assert :ok = DerivedAgent.validate(agent)

    assert {:error, {:invalid_derived_agent, :jido_definition_mismatch}} =
             agent
             |> Map.update!(:jido_definition, &%{&1 | description: "changed"})
             |> DerivedAgent.validate()

    assert {:error, {:invalid_derived_agent, :invariant_mismatch}} =
             agent
             |> Map.update!(:invariant_hash, &(&1 + 1))
             |> DerivedAgent.validate()
  end

  test "boundary options and document fields fail with validation errors" do
    document = AgentDocuments.greeter("boundary", "Boundary")
    {:ok, derived} = Lowerer.lower(document)
    stored = StoredAgent.from_document(derived.document, :lazy, DateTime.utc_now())

    assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(stored, activation: :eager)
    assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(:not_an_object)
    assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(document, [:not_a_keyword])
    assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(document, unknown: true)
    assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(document, activation: :invalid)

    for invalid_id <- [nil, "", "Upper", String.duplicate("a", 65)] do
      assert {:error, %Jido.Error.ValidationError{}} =
               document |> Map.put("id", invalid_id) |> Lowerer.lower()
    end

    assert {:error, %Jido.Error.ValidationError{}} =
             document |> Map.put("name", 123) |> Lowerer.lower()

    assert {:error, %Jido.Error.ValidationError{}} =
             document |> Map.put("description", String.duplicate("x", 501)) |> Lowerer.lower()
  end

  test "missing optional labels use stable defaults" do
    document =
      "defaults"
      |> AgentDocuments.greeter("Defaults")
      |> Map.delete("name")
      |> Map.delete("description")

    assert {:ok, derived} = Lowerer.lower(document)
    assert derived.document["name"] == "defaults"
    assert derived.document["description"] == ""
  end

  test "JSON validation rejects invalid strings, keys, and nested values" do
    document = AgentDocuments.greeter("json", "JSON")

    assert {:error, %Jido.Error.ValidationError{}} =
             document |> Map.put("name", <<255>>) |> Lowerer.lower()

    assert {:error, %Jido.Error.ValidationError{}} =
             document |> Map.put(:atom_key, true) |> Lowerer.lower()

    assert {:error, %Jido.Error.ValidationError{}} =
             document |> Map.put("initial_state", [%{bad: {:tuple, :value}}]) |> Lowerer.lower()
  end

  test "DerivedAgent validates every trusted boundary" do
    {:ok, agent} = Lowerer.lower(AgentDocuments.greeter("derived", "Derived"))

    assert {:error, {:invalid_derived_agent, :expected_derived_agent}} =
             DerivedAgent.validate(%{})

    assert {:error, {:invalid_derived_agent, :invalid_canonical_document}} =
             DerivedAgent.validate(%{agent | document: :invalid})

    invalid_utf8 = Map.put(agent.document, "name", <<255>>)

    assert {:error, {:invalid_derived_agent, :non_json_public_value}} =
             DerivedAgent.validate(%{agent | document: invalid_utf8})

    assert {:error, {:invalid_derived_agent, :identity_mismatch}} =
             DerivedAgent.validate(%{agent | id: "different"})

    assert {:error, {:invalid_derived_agent, :invalid_runtime_intent}} =
             DerivedAgent.validate(%{agent | activation: :invalid})

    assert {:error, {:invalid_derived_agent, :public_contract_mismatch}} =
             DerivedAgent.validate(%{
               agent
               | contract: Map.put(agent.contract, "schema", %{})
             })

    assert {:error, {:invalid_derived_agent, :initial_state_mismatch}} =
             DerivedAgent.validate(%{agent | initial_state: %{data: %{}}})

    assert {:error, {:invalid_derived_agent, :invalid_canonical_document}} =
             DerivedAgent.validate(%{agent | document: Map.delete(agent.document, "name")})

    assert {:error, {:invalid_derived_agent, :invalid_canonical_document}} =
             DerivedAgent.validate(%{agent | document: Map.put(agent.document, "id", 123)})

    assert {:error, {:invalid_derived_agent, :identity_mismatch}} =
             DerivedAgent.validate(%{agent | contract: :invalid})

    assert {:error, {:invalid_derived_agent, :initial_state_mismatch}} =
             DerivedAgent.validate(%{agent | initial_state: %{data: self()}})

    invalid_routes = %{agent.jido_definition | routes: [%{path: "invalid", handler: %{}}]}

    assert {:error, {:invalid_derived_agent, :public_contract_mismatch}} =
             DerivedAgent.validate(%{agent | jido_definition: invalid_routes})
  end
end
