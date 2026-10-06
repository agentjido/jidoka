defmodule Jidoka.Actors.LowererTest do
  use ExUnit.Case, async: true

  alias Jidoka.Actors.{DerivedActor, Lowerer, StoredActor}
  alias JidokaTest.ActorDocuments

  test "an inline JSON Schema and stable Action ID lower into trusted Jido data" do
    document = ActorDocuments.greeter("alice", "Alice")

    assert {:ok, lowering} = Lowerer.lower(document)
    assert %DerivedActor{} = lowering
    assert lowering.id == "alice"
    assert lowering.enabled == false
    assert lowering.activation == :lazy
    assert lowering.document["initial_state"]["greetings"] == 0
    assert lowering.initial_state == %{data: lowering.document["initial_state"]}
    assert [%{target: Jidoka.Actions.Greet}] = lowering.jido_definition.routes
    assert :ok = DerivedActor.validate(lowering)

    assert {:ok, instance} =
             Jido.Agent.instantiate(lowering.jido_definition,
               id: lowering.id,
               state: lowering.initial_state
             )

    assert instance.state.data["label"] == "Alice"
  end

  test "structural validation rejects altered internal runtime data" do
    assert {:ok, actor} = Lowerer.lower(ActorDocuments.greeter("altered", "Altered"))

    definition = %{actor.jido_definition | schema: Zoi.object(%{data: Zoi.any()})}
    malformed = %{actor | jido_definition: definition}

    assert {:error, {:invalid_derived_actor, :invariant_mismatch}} =
             DerivedActor.validate(malformed)

    assert {:error, {:invalid_derived_actor, :identity_mismatch}} =
             DerivedActor.validate(%{actor | contract: %URI{}})
  end

  test "caller activation changes intent but a new document stays disabled" do
    assert {:ok, actor} =
             "eager"
             |> ActorDocuments.greeter("Eager")
             |> Lowerer.lower(activation: :eager)

    assert actor.enabled == false
    assert actor.activation == :eager

    assert {:error, %Jido.Error.ValidationError{}} =
             Lowerer.lower(ActorDocuments.greeter("invalid", "Invalid"), activation: :invalid)
  end

  test "the canonical product document survives a JSON round trip" do
    assert {:ok, lowering} =
             "counter"
             |> ActorDocuments.counter("Counter", %{"count" => 4})
             |> Lowerer.lower()

    stored = lowering.document |> Jason.encode!() |> Jason.decode!()

    assert {:ok, restored} = Lowerer.lower(stored)
    assert restored.document == lowering.document

    assert restored.document["initial_state"] == %{
             "label" => "Counter",
             "count" => 4,
             "last_change" => 0
           }

    assert restored.initial_state == %{data: restored.document["initial_state"]}
  end

  test "a stored Actor re-derives saved intent and identical runtime data" do
    assert {:ok, original} =
             "counter"
             |> ActorDocuments.counter("Counter", %{"count" => 4})
             |> Lowerer.lower(activation: :eager)

    stored =
      original.document
      |> Jason.encode!()
      |> Jason.decode!()
      |> StoredActor.from_document(:eager, DateTime.utc_now())
      |> Map.put(:enabled, true)

    assert {:ok, restored} = Lowerer.lower(stored)
    assert restored.enabled == true
    assert restored.activation == :eager
    assert restored.document === original.document
    assert restored.jido_definition === original.jido_definition
    assert restored.initial_state === original.initial_state
  end

  test "the public derived contract contains JSON data only" do
    assert {:ok, actor} = Lowerer.lower(ActorDocuments.greeter("public", "Public"))

    assert actor.contract["type"] == "jidoka.actor.contract"
    assert actor.contract["operations"] === DerivedActor.operations(actor)
    assert json_value?(actor.contract)
    assert Jason.decode!(Jason.encode!(actor.contract)) === actor.contract
  end

  test "an unknown Action is rejected without creating an atom" do
    unknown = "actions/unknown-#{System.unique_integer([:positive])}/v1"
    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end

    document =
      "unsafe"
      |> ActorDocuments.greeter("Unsafe")
      |> put_in(["routes", Access.at(0), "action_id"], unknown)

    assert {:error, _reason} = Lowerer.lower(document)
    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
  end

  test "initial state must satisfy the inline schema" do
    document =
      "invalid-state"
      |> ActorDocuments.counter("Invalid")
      |> put_in(["initial_state", "count"], "four")

    assert {:error, _reason} = Lowerer.lower(document)
  end

  test "unsupported JSON Schema forms fail instead of becoming any values" do
    document =
      "unsupported-schema"
      |> ActorDocuments.greeter("Unsupported")
      |> put_in(["schema", "$ref"], "#/$defs/state")

    assert {:error, %Jido.Error.ValidationError{message: message}} = Lowerer.lower(document)

    assert message =~ "unsupported keywords"
  end

  test "version 1 rejects schema combinations that Zoi cannot enforce exactly" do
    document =
      "unsupported-composition"
      |> ActorDocuments.greeter("Unsupported")
      |> put_in(
        ["schema", "properties", "label"],
        %{
          "oneOf" => [
            %{"type" => "string"},
            %{"type" => "integer"}
          ]
        }
      )

    assert {:error, %Jido.Error.ValidationError{message: message}} = Lowerer.lower(document)

    assert message =~ "declare a supported type"
  end

  test "an Action must be compatible with the Actor state schema" do
    document =
      "wrong-action"
      |> ActorDocuments.greeter("Wrong action")
      |> put_in(["routes", Access.at(0), "action_id"], "actions/increment/v1")

    assert {:error, %Jido.Error.ValidationError{message: message}} = Lowerer.lower(document)
    assert message =~ "Action state requirements"
  end

  test "invalid Action defaults fail during lowering" do
    document =
      "bad-default"
      |> ActorDocuments.counter("Bad default")
      |> put_in(["routes", Access.at(0), "defaults", "amount"], "two")

    assert {:error, {:invalid_action_input, :defaults, :amount, _reason}} =
             Lowerer.lower(document)
  end

  test "an explicit non-object Action default is not treated as missing" do
    document =
      "bad-default-shape"
      |> ActorDocuments.counter("Bad default shape")
      |> put_in(["routes", Access.at(0), "defaults"], nil)

    assert {:error, {:invalid_action_input, :defaults, nil}} = Lowerer.lower(document)
  end

  test "deployment lifecycle fields are not part of the product document" do
    document = Map.put(ActorDocuments.greeter("alice", "Alice"), "enabled", false)

    assert {:error, %Jido.Error.ValidationError{message: message}} = Lowerer.lower(document)

    assert message =~ "unknown fields"
  end

  test "every value in the portable document must be JSON data" do
    invalid_documents = [
      put_in(ActorDocuments.greeter("tuple", "Tuple"), ["metadata", "bad"], {:not, "json"}),
      put_in(ActorDocuments.greeter("atom-key", "Atom key"), ["metadata"], %{kind: "bad"}),
      put_in(ActorDocuments.greeter("struct", "Struct"), ["metadata", "bad"], %URI{})
    ]

    for document <- invalid_documents do
      assert {:error, %Jido.Error.ValidationError{message: message}} = Lowerer.lower(document)
      assert message =~ "Actor document"
    end
  end

  test "version 1 accepts only its supported JSON Schema dialect" do
    document =
      "wrong-dialect"
      |> ActorDocuments.greeter("Wrong dialect")
      |> put_in(["schema", "$schema"], "https://json-schema.org/draft/1900-01/schema")

    assert {:error, %Jido.Error.ValidationError{message: message}} = Lowerer.lower(document)
    assert message =~ "dialect is not supported"
  end

  test "an Action cannot write a value rejected by the Actor state schema" do
    document =
      "wrong-output"
      |> ActorDocuments.greeter("Wrong output")
      |> put_in(["schema", "properties", "last_response", "type"], "integer")

    assert {:error, %Jido.Error.ValidationError{message: message}} = Lowerer.lower(document)
    assert message =~ "Action state requirements"
  end

  test "an Action cannot claim that it preserves state refinements" do
    document =
      "bounded-output"
      |> ActorDocuments.greeter("Bounded output")
      |> put_in(["schema", "properties", "greetings", "maximum"], 0)

    assert {:error, %Jido.Error.ValidationError{message: message}} = Lowerer.lower(document)
    assert message =~ "cannot prove Actor schema refinements"
  end

  test "explicit null is not treated as an omitted optional field" do
    null_dialect =
      "null-dialect"
      |> ActorDocuments.greeter("Null dialect")
      |> put_in(["schema", "$schema"], nil)

    null_limit =
      "null-limit"
      |> ActorDocuments.greeter("Null limit")
      |> put_in(["schema", "properties", "greetings", "maximum"], nil)

    null_priority =
      "null-priority"
      |> ActorDocuments.greeter("Null priority")
      |> put_in(["routes", Access.at(0), "priority"], nil)

    null_name = Map.put(ActorDocuments.greeter("null-name", "Null name"), "name", nil)

    for document <- [null_dialect, null_limit, null_priority, null_name] do
      assert {:error, %Jido.Error.ValidationError{}} = Lowerer.lower(document)
    end
  end

  test "an Action cannot read an optional Actor state field" do
    document =
      "optional-input"
      |> ActorDocuments.greeter("Optional input")
      |> update_in(["schema", "required"], &List.delete(&1, "label"))

    assert {:error, %Jido.Error.ValidationError{message: message}} = Lowerer.lower(document)
    assert message =~ "Action state requirements"
  end

  defp json_value?(value)
       when is_nil(value) or is_boolean(value) or is_number(value) or is_binary(value),
       do: true

  defp json_value?(value) when is_list(value), do: Enum.all?(value, &json_value?/1)

  defp json_value?(value) when is_map(value) and not is_struct(value) do
    Enum.all?(value, fn {key, item} -> is_binary(key) and json_value?(item) end)
  end

  defp json_value?(_value), do: false
end
