defmodule Jidoka.Capabilities.AgentDocumentsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors.Actor
  alias Jidoka.Capabilities
  alias JidokaTest.AshData

  test "the Catalog lists Agent definitions without creating Actors" do
    assert Enum.map(Capabilities.agents(), & &1["id"]) == [
             "jidoka/agents/counter",
             "jidoka/agents/greeter",
             "jidoka/agents/react"
           ]

    assert AshData.count(Actor) == 0
  end

  test "a Catalog Agent definition creates one canonical Actor document" do
    assert {:ok, document} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{
               id: "welcome",
               name: "Welcome",
               description: "Greets a new user."
             })

    assert document["id"] == "welcome"
    assert document["name"] == "Welcome"
    assert document["description"] == "Greets a new user."

    assert get_in(document, ["definition", "definition", "module"]) == %{
             "id" => "jidoka/agents/greeter",
             "vsn" => 1
           }

    assert {:ok, canonical} = Jidoka.Actors.validate(document)
    assert canonical == document
    assert AshData.count(Actor) == 0

    assert {:ok, %{id: "welcome"}} = Jidoka.Actors.create(document)
    assert AshData.count(Actor) == 1
  end

  test "an instance uses Catalog display defaults when optional values are nil" do
    assert {:ok, document} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{
               id: "welcome",
               name: nil,
               description: nil
             })

    assert document["name"] == "jidoka_greeter"
    assert document["description"] == "A JSON-authored greeter."
    assert {:ok, ^document} = Jidoka.Actors.validate(document)
  end

  test "the ReAct Agent accepts an instance model and keeps its Catalog tools" do
    assert {:ok, document} =
             Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: "jido",
               name: "Anchor",
               model: "openai:gpt-5-mini"
             })

    plugin = get_in(document, ["definition", "definition", "plugins", Access.at(0), "data"])

    assert plugin["config"]["model"] == "openai:gpt-5-mini"

    assert plugin["tools"] == [
             %{"id" => "actions/add/v1", "vsn" => 1},
             %{"id" => "actions/multiply/v1", "vsn" => 1}
           ]

    assert {:ok, canonical} = Jidoka.Actors.validate(document)
    assert canonical == document
  end

  test "invalid Agent references and instance values fail before Actor storage" do
    assert {:error, :unknown_agent_capability} =
             Capabilities.instantiate_agent("missing/agent", %{id: "missing"})

    assert {:error, :invalid_agent_instance} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{})

    assert {:error, :agent_capability_has_no_model} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{
               id: "greeter",
               model: "openai:gpt-5-mini"
             })

    assert {:error, :invalid_agent_instance} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{
               id: "greeter",
               name: String.duplicate("n", 201)
             })

    assert AshData.count(Actor) == 0
  end
end
