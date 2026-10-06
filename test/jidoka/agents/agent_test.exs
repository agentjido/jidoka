defmodule Jidoka.Agents.AgentTest do
  use Jidoka.DataCase, async: true

  alias Jidoka.Repo
  alias Jidoka.Agents.Lowerer
  alias Jidoka.Agents.Legacy.Agent
  alias JidokaTest.AgentDocuments

  test "stores the product definition and explicit initial state" do
    request =
      "alice"
      |> AgentDocuments.greeter("Alice")
      |> put_in(["initial_state", "greetings"], 3)
      |> put_in(["initial_state", "last_message"], "Before boot")

    assert {:ok, spec} =
             request |> Agent.create_changeset(activation: :eager) |> Repo.insert()

    assert %Agent{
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
    assert spec.definition["type"] == "jidoka.agent"
    assert spec.definition["version"] == 1
    assert spec.definition["schema"]["type"] == "object"

    assert {:ok, lowering} = spec |> Agent.document() |> Lowerer.lower()
    assert lowering.document["initial_state"]["greetings"] == 3
    assert lowering.initial_state.data["last_message"] == "Before boot"
    refute Map.has_key?(lowering.document, "enabled")
    refute Map.has_key?(lowering.document, "activation")
  end

  test "rejects an unknown Action before it writes a row" do
    request =
      "unsafe"
      |> AgentDocuments.greeter("Unsafe")
      |> put_in(["routes", Access.at(0), "action_id"], "actions/unknown/v1")

    changeset = Agent.create_changeset(request)

    refute changeset.valid?
    assert %{definition: [_message]} = errors_on(changeset)
    refute Repo.get(Agent, "unsafe")
  end

  test "rejects values that JSON storage would change" do
    request =
      "unsafe-default"
      |> AgentDocuments.greeter("Unsafe default")
      |> put_in(["routes", Access.at(0), "defaults"], %{"message" => :message})

    changeset = Agent.create_changeset(request)

    refute changeset.valid?
    assert %{definition: [_message]} = errors_on(changeset)
  end
end
