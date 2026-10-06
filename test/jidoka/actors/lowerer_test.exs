defmodule Jidoka.Actors.LowererTest do
  use ExUnit.Case, async: true

  alias Jidoka.Actors.Lowerer
  alias JidokaTest.ActorDocuments

  test "an inline JSON Schema and stable Action ID lower into trusted Jido data" do
    document = ActorDocuments.greeter("alice", "Alice")

    assert {:ok, lowering} = Lowerer.lower(document)
    assert lowering.id == "alice"
    assert lowering.document["initial_state"]["greetings"] == 0
    assert lowering.initial_state == %{data: lowering.document["initial_state"]}
    assert [%{target: Jidoka.Actions.Greet}] = lowering.jido_definition.routes

    assert {:ok, instance} =
             Jido.Agent.instantiate(lowering.jido_definition,
               id: lowering.id,
               state: lowering.initial_state
             )

    assert instance.state.data["label"] == "Alice"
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

  test "an Action cannot read an optional Actor state field" do
    document =
      "optional-input"
      |> ActorDocuments.greeter("Optional input")
      |> update_in(["schema", "required"], &List.delete(&1, "label"))

    assert {:error, %Jido.Error.ValidationError{message: message}} = Lowerer.lower(document)
    assert message =~ "Action state requirements"
  end
end
