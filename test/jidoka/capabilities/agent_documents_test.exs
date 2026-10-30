defmodule Jidoka.Capabilities.AgentDocumentsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Agents.Agent
  alias Jidoka.Capabilities
  alias JidokaTest.AshData

  test "the Catalog lists Agent definitions without creating Agents" do
    assert Enum.map(Capabilities.agent_definitions(), & &1["id"]) == [
             "jidoka/agents/counter",
             "jidoka/agents/greeter",
             "jidoka/agents/react"
           ]

    assert AshData.count(Agent) == 0
  end

  test "a Catalog Agent definition creates one canonical Agent document" do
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

    assert {:ok, canonical} = Jidoka.Agents.validate(document)
    assert canonical == document
    assert AshData.count(Agent) == 0

    assert {:ok, %{id: "welcome"}} = Jidoka.Agents.create(document)
    assert AshData.count(Agent) == 1
  end

  test "one Agent Definition creates independent Agents" do
    assert {:ok, first} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{id: "first-agent"})

    assert {:ok, second} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{id: "second-agent"})

    assert first["id"] == "first-agent"
    assert second["id"] == "second-agent"
    assert first["definition"] == second["definition"]

    assert {:ok, %{id: "first-agent"}} = Jidoka.Agents.create(first)
    assert {:ok, %{id: "second-agent"}} = Jidoka.Agents.create(second)
    assert AshData.count(Agent) == 2
  end

  test "an Agent uses Catalog display defaults when optional values are nil" do
    assert {:ok, document} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{
               id: "welcome",
               name: nil,
               description: nil
             })

    assert document["name"] == "jidoka_greeter"
    assert document["description"] == "A JSON-authored greeter."
    assert {:ok, ^document} = Jidoka.Agents.validate(document)
  end

  test "the ReAct Agent accepts its model and keeps its Catalog tools" do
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

    assert {:ok, canonical} = Jidoka.Agents.validate(document)
    assert canonical == document
  end

  test "invalid Agent Definition references and Agent values fail before storage" do
    assert {:error, :unknown_agent_capability} =
             Capabilities.instantiate_agent("missing/agent", %{id: "missing"})

    assert {:error, :invalid_agent} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{})

    assert {:error, :agent_capability_has_no_model} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{
               id: "greeter",
               model: "openai:gpt-5-mini"
             })

    assert {:error, :invalid_agent} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{
               id: "greeter",
               name: String.duplicate("n", 201)
             })

    assert AshData.count(Agent) == 0
  end
end
