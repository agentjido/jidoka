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

  test "Agent builders return the same canonical display values" do
    attrs = %{
      id: "trimmed-agent",
      name: "  Trimmed Agent  ",
      description: "  A canonical description.  "
    }

    assert {:ok, capability_document} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", attrs)

    assert {:ok, public_document} = Jidoka.instantiate_agent("jidoka/agents/greeter", attrs)

    assert capability_document["name"] == "Trimmed Agent"
    assert capability_document["description"] == "A canonical description."
    assert public_document == capability_document
    assert {:ok, ^public_document} = Jidoka.Agents.validate(public_document)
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

  test "the ReAct Agent accepts a validated prompt" do
    assert {:ok, document} =
             Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: "prompted-agent",
               prompt: "Use only verified evidence."
             })

    config =
      get_in(document, ["definition", "definition", "plugins", Access.at(0), "data", "config"])

    assert config["instructions"] == "Use only verified evidence."
    assert {:ok, ^document} = Jidoka.Agents.validate(document)
  end

  test "a Skill adds instructions without granting browser capabilities" do
    assert {:ok, document} =
             Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: "browser-agent",
               capabilities: ["skills/web-browsing"]
             })

    plugins = get_in(document, ["definition", "definition", "plugins"])

    browser_manifest =
      Enum.find(
        List.wrap(Jido.Browser.Plugin.__jido_catalog_manifest__()),
        &(&1.target == Jido.Browser.Plugin)
      )

    refute Enum.any?(plugins, fn plugin ->
             plugin["provider"] == %{"id" => browser_manifest.id, "vsn" => browser_manifest.vsn}
           end)

    ai_plugin = Enum.find(plugins, &(&1["provider"]["id"] == "jido.ai/agent"))
    assert length(ai_plugin["data"]["tools"]) == 2

    assert {:ok, definition} = Capabilities.decode_agent(document["definition"])

    assert definition.metadata["jidoka_capabilities"] == %{
             "skills" => [
               %{"id" => "skills/web-browsing", "vsn" => 1}
             ]
           }

    assert {:ok, canonical} = Jidoka.Agents.validate(document)
    assert canonical == document
    refute Map.has_key?(document["initial_state"], "browser")
  end

  test "the web-browsing profile adds its Skill and browser capabilities" do
    assert {:ok, document} =
             Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: "browser-agent",
               capabilities: ["profiles/web-browsing"]
             })

    plugins = get_in(document, ["definition", "definition", "plugins"])

    browser_manifest =
      Enum.find(
        List.wrap(Jido.Browser.Plugin.__jido_catalog_manifest__()),
        &(&1.target == Jido.Browser.Plugin)
      )

    assert Enum.any?(plugins, fn plugin ->
             plugin["provider"] == %{"id" => browser_manifest.id, "vsn" => browser_manifest.vsn}
           end)

    ai_plugin = Enum.find(plugins, &(&1["provider"]["id"] == "jido.ai/agent"))

    web_fetch =
      Enum.find(
        List.wrap(Jido.Browser.Actions.WebFetch.__jido_catalog_manifest__()),
        &(&1.target == Jido.Browser.Actions.WebFetch)
      )

    assert %{"id" => web_fetch.id, "vsn" => web_fetch.vsn} in ai_plugin["data"]["tools"]
    assert length(ai_plugin["data"]["tools"]) == 22

    assert {:ok, definition} = Capabilities.decode_agent(document["definition"])

    assert definition.metadata["jidoka_capabilities"] == %{
             "skills" => [
               %{"id" => "skills/web-browsing", "vsn" => 1}
             ]
           }

    assert {:ok, canonical} = Jidoka.Agents.validate(document)
    assert canonical == document
    assert get_in(document, ["initial_state", "browser", "headless"])
  end

  test "Agent Skill metadata must resolve through the trusted Catalog" do
    assert {:ok, document} =
             Capabilities.instantiate_agent("jidoka/agents/react", %{id: "forged-skill-agent"})

    assert {:ok, definition} = Capabilities.decode_agent(document["definition"])

    forged = %{
      definition
      | metadata: %{
          "jidoka_capabilities" => %{
            "skills" => [%{"id" => "skills/web-browsing", "vsn" => 999}]
          }
        }
    }

    assert {:error, :invalid_agent_skill_metadata} =
             Capabilities.put_agent_tool_sources(%{}, forged)
  end

  test "only assignable library entries can be selected by an Agent" do
    assert {:ok, schema_manifest} =
             Jidoka.capability({"jidoka/schemas/react-agent-state", 1})

    refute schema_manifest["assignable_to_agent"]

    assert {:error,
            {:capability_not_assignable_to_agent, {"jidoka/schemas/react-agent-state", 1},
             :schema}} =
             Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: "invalid-capability-agent",
               capabilities: [%{"id" => "jidoka/schemas/react-agent-state", "vsn" => 1}]
             })

    assert {:error, :agent_does_not_support_tools} =
             Capabilities.instantiate_agent("jidoka/agents/greeter", %{
               id: "non-ai-agent",
               capabilities: [
                 Enum.find(
                   List.wrap(Jido.Browser.Actions.WebFetch.__jido_catalog_manifest__()),
                   &(&1.target == Jido.Browser.Actions.WebFetch)
                 ).id
               ]
             })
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
