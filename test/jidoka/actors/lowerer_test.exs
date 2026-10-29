defmodule Jidoka.Actors.LowererTest do
  use ExUnit.Case, async: true

  alias Jidoka.Actors.{DerivedActor, Lowerer, StoredActor}
  alias Jidoka.Capabilities.Agents.{Greeter, React}
  alias JidokaTest.ActorDocuments

  test "a version 1 Authoring document lowers into trusted Jido data" do
    document = ActorDocuments.greeter("greeter", "Greeter")

    refute Map.has_key?(document["definition"]["definition"], "topology")
    assert {:ok, actor} = Lowerer.lower(document)
    assert actor.document == document
    assert actor.id == "greeter"
    assert actor.jido_definition.module == Greeter
    assert actor.initial_state.data["label"] == "Greeter"

    assert [%{path: "actor.greet", handler: %{target: Jidoka.Capabilities.Actions.Greet}}] =
             actor.jido_definition.routes

    assert [%{"kind" => "action", "target_id" => "actions/greet/v1"}] =
             DerivedActor.operations(actor)
  end

  test "the ReAct example resolves its extension and derived route" do
    assert {:ok, document} =
             Jidoka.Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: "jido",
               name: "Jido"
             })

    assert {:ok, actor} = Lowerer.lower(document)
    assert actor.jido_definition.module == React

    assert [%{path: "jido.ai.request", handler: %{target: Jido.AI.Reasoning.ReAct}}] =
             actor.jido_definition.routes

    assert [operation] = DerivedActor.operations(actor)
    assert operation["kind"] == "flow"
    assert operation["target_id"] == "jido.ai/reasoning/react"
  end

  test "caller activation changes intent but a new document stays disabled" do
    assert {:ok, actor} =
             "eager"
             |> ActorDocuments.greeter("Eager")
             |> Lowerer.lower(activation: :eager)

    assert actor.activation == :eager
    refute actor.enabled
  end

  test "the canonical document survives a JSON round trip" do
    document = ActorDocuments.counter("counter", "Counter", %{"count" => 4})
    restored = document |> Jason.encode!() |> Jason.decode!()

    assert {:ok, lowering} = Lowerer.lower(restored)
    assert lowering.document == document
    assert lowering.initial_state.data["count"] == 4
  end

  test "a stored Actor re-derives the same trusted values" do
    assert {:ok, original} =
             "counter"
             |> ActorDocuments.counter("Counter", %{"count" => 4})
             |> Lowerer.lower(activation: :eager)

    stored = StoredActor.from_document(original.document, :eager, DateTime.utc_now())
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
      ActorDocuments.greeter("unknown", "Unknown")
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
      ActorDocuments.greeter("mismatch", "Mismatch")
      |> put_in(["initial_state", "data", "label"], "Different")

    assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(document)
  end

  test "only the version 1 Actor envelope is accepted" do
    document = Map.put(ActorDocuments.greeter("version", "Version"), "version", 2)
    assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(document)
  end

  test "unknown envelope fields are rejected" do
    document = Map.put(ActorDocuments.greeter("field", "Field"), "routes", [])

    assert {:error, %Jido.Error.ValidationError{details: %{fields: ["routes"]}}} =
             Lowerer.lower(document)
  end

  test "Agent topology is not part of the Jidoka Authoring document" do
    document = ActorDocuments.greeter("topology", "Topology")

    with_topology =
      put_in(
        document,
        ["definition", "definition", "topology"],
        %{"agents" => [], "connections" => []}
      )

    assert {:error, :agent_topology_not_supported} = Lowerer.lower(with_topology)
  end

  test "every public value must be JSON data" do
    document = Map.put(ActorDocuments.greeter("tuple", "Tuple"), "bad", {:not, "json"})
    assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(document)
  end

  test "structural validation rejects altered trusted data" do
    assert {:ok, actor} = Lowerer.lower(ActorDocuments.greeter("altered", "Altered"))
    assert :ok = DerivedActor.validate(actor)

    assert {:error, {:invalid_derived_actor, :jido_definition_mismatch}} =
             actor
             |> Map.update!(:jido_definition, &%{&1 | description: "changed"})
             |> DerivedActor.validate()

    assert {:error, {:invalid_derived_actor, :invariant_mismatch}} =
             actor
             |> Map.update!(:invariant_hash, &(&1 + 1))
             |> DerivedActor.validate()
  end

  test "boundary options and document fields fail with validation errors" do
    document = ActorDocuments.greeter("boundary", "Boundary")
    {:ok, derived} = Lowerer.lower(document)
    stored = StoredActor.from_document(derived.document, :lazy, DateTime.utc_now())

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
      |> ActorDocuments.greeter("Defaults")
      |> Map.delete("name")
      |> Map.delete("description")

    assert {:ok, derived} = Lowerer.lower(document)
    assert derived.document["name"] == "defaults"
    assert derived.document["description"] == ""
  end

  test "JSON validation rejects invalid strings, keys, and nested values" do
    document = ActorDocuments.greeter("json", "JSON")

    assert {:error, %Jido.Error.ValidationError{}} =
             document |> Map.put("name", <<255>>) |> Lowerer.lower()

    assert {:error, %Jido.Error.ValidationError{}} =
             document |> Map.put(:atom_key, true) |> Lowerer.lower()

    assert {:error, %Jido.Error.ValidationError{}} =
             document |> Map.put("initial_state", [%{bad: {:tuple, :value}}]) |> Lowerer.lower()
  end

  test "DerivedActor validates every trusted boundary" do
    {:ok, actor} = Lowerer.lower(ActorDocuments.greeter("derived", "Derived"))

    assert {:error, {:invalid_derived_actor, :expected_derived_actor}} =
             DerivedActor.validate(%{})

    assert {:error, {:invalid_derived_actor, :invalid_canonical_document}} =
             DerivedActor.validate(%{actor | document: :invalid})

    invalid_utf8 = Map.put(actor.document, "name", <<255>>)

    assert {:error, {:invalid_derived_actor, :non_json_public_value}} =
             DerivedActor.validate(%{actor | document: invalid_utf8})

    assert {:error, {:invalid_derived_actor, :identity_mismatch}} =
             DerivedActor.validate(%{actor | id: "different"})

    assert {:error, {:invalid_derived_actor, :invalid_runtime_intent}} =
             DerivedActor.validate(%{actor | activation: :invalid})

    assert {:error, {:invalid_derived_actor, :public_contract_mismatch}} =
             DerivedActor.validate(%{
               actor
               | contract: Map.put(actor.contract, "schema", %{})
             })

    assert {:error, {:invalid_derived_actor, :initial_state_mismatch}} =
             DerivedActor.validate(%{actor | initial_state: %{data: %{}}})

    assert {:error, {:invalid_derived_actor, :invalid_canonical_document}} =
             DerivedActor.validate(%{actor | document: Map.delete(actor.document, "name")})

    assert {:error, {:invalid_derived_actor, :invalid_canonical_document}} =
             DerivedActor.validate(%{actor | document: Map.put(actor.document, "id", 123)})

    assert {:error, {:invalid_derived_actor, :identity_mismatch}} =
             DerivedActor.validate(%{actor | contract: :invalid})

    assert {:error, {:invalid_derived_actor, :initial_state_mismatch}} =
             DerivedActor.validate(%{actor | initial_state: %{data: self()}})

    invalid_routes = %{actor.jido_definition | routes: [%{path: "invalid", handler: %{}}]}

    assert {:error, {:invalid_derived_actor, :public_contract_mismatch}} =
             DerivedActor.validate(%{actor | jido_definition: invalid_routes})
  end
end
