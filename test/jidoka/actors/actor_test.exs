defmodule Jidoka.Actors.ActorTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors.{Lowerer, Store, StoredActor}
  alias JidokaTest.{ActorDocuments, AshData}

  test "stores the product definition and explicit initial state" do
    request =
      "alice"
      |> ActorDocuments.greeter("Alice")
      |> put_in(["initial_state", "greetings"], 3)
      |> put_in(["initial_state", "last_message"], "Before boot")

    assert {:ok, derived} = Lowerer.lower(request, activation: :eager)
    assert {:ok, spec} = Store.create(derived)

    assert %StoredActor{
             id: "alice",
             name: "Alice",
             enabled: false,
             activation: :eager,
             initial_state: %{
               "label" => "Alice",
               "greetings" => 3,
               "last_message" => "Before boot",
               "last_response" => nil
             }
           } = spec

    refute Map.has_key?(spec.definition, "id")
    refute Map.has_key?(spec.definition, "initial_state")
    refute Map.has_key?(spec.definition, "enabled")
    refute Map.has_key?(spec.definition, "activation")
    assert spec.definition["type"] == "jidoka.actor"
    assert spec.definition["version"] == 1
    assert spec.definition["schema"]["type"] == "object"

    assert {:ok, lowering} = Lowerer.lower(spec)
    assert lowering.document["initial_state"]["greetings"] == 3
    assert lowering.initial_state.data["last_message"] == "Before boot"
    assert lowering.enabled == false
    assert lowering.activation == :eager
    refute Map.has_key?(lowering.document, "enabled")
    refute Map.has_key?(lowering.document, "activation")
  end

  test "rejects an unknown Action before it writes a row" do
    request =
      "unsafe"
      |> ActorDocuments.greeter("Unsafe")
      |> put_in(["routes", Access.at(0), "action_id"], "actions/unknown/v1")

    assert {:error, _reason} = Lowerer.lower(request)
    refute AshData.actor("unsafe")
  end

  test "rejects values that JSON storage would change" do
    request =
      "unsafe-default"
      |> ActorDocuments.greeter("Unsafe default")
      |> put_in(["routes", Access.at(0), "defaults"], %{"message" => :message})

    assert {:error, _reason} = Lowerer.lower(request)
  end
end
