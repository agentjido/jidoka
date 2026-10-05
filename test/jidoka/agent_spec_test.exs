defmodule Jidoka.AgentSpecTest do
  use Jidoka.DataCase, async: true

  alias Jidoka.{AgentDefinition, AgentSpec, AgentView, Repo}

  test "stores portable desired data and explicit initial state" do
    request =
      "alice"
      |> AgentView.greeter_request("Alice")
      |> Map.put("initial_state", %{
        "label" => "Alice",
        "greetings" => 3,
        "last_message" => "Before boot"
      })

    assert {:ok, spec} =
             request
             |> AgentSpec.create_changeset(activation: :eager)
             |> Repo.insert()

    assert %AgentSpec{
             id: "alice",
             name: "Alice",
             enabled: true,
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

    assert {:ok, compiled} = spec |> AgentSpec.document() |> AgentDefinition.new()
    assert compiled.initial_state.greetings == 3
    assert compiled.initial_state.last_message == "Before boot"
  end

  test "rejects an Agent specification that selects an unknown capability" do
    request =
      "unsafe"
      |> AgentView.greeter_request("Unsafe")
      |> put_in(["routes", Access.at(0), "action_id"], "actions/unknown/v1")

    changeset = AgentSpec.create_changeset(request)

    refute changeset.valid?
    assert %{definition: [_message]} = errors_on(changeset)
    refute Repo.get(AgentSpec, "unsafe")
  end

  test "rejects values that JSON storage would change" do
    request =
      "unsafe-default"
      |> AgentView.greeter_request("Unsafe default")
      |> put_in(["routes", Access.at(0), "defaults"], %{"message" => :message})

    changeset = AgentSpec.create_changeset(request)

    refute changeset.valid?
    assert %{definition: [_message]} = errors_on(changeset)
  end
end
