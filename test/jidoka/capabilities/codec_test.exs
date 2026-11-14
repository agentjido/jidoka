defmodule Jidoka.Capabilities.CodecTest do
  use ExUnit.Case, async: true

  alias Jidoka.Capabilities
  alias Jidoka.Capabilities.Agents.Greeter

  test "catalog starts with action lists and plugin maps" do
    catalog = start_supervised!({Capabilities.Catalog, name: nil})

    for module <- [Jido.Browser.Actions.WebFetch, Jido.Browser.Plugin] do
      entry = Enum.find(List.wrap(module.__jido_catalog_manifest__()), &(&1.target == module))
      assert {:ok, {_kind, ^module}} = Capabilities.Catalog.fetch({entry.id, entry.vsn}, catalog)
    end
  end

  test "encodes and decodes one trusted Agent definition" do
    definition = Greeter.definition()

    assert {:ok, document} = Capabilities.encode_agent(definition)
    refute get_in(document, ["definition", "topology"])

    assert {:ok, decoded} = Capabilities.decode_agent(document)
    assert decoded.id == definition.id
    assert decoded.name == definition.name
    assert Enum.map(decoded.routes, & &1.path) == ["agent.greet"]
  end

  test "projects a public operation contract from a trusted route" do
    [route] = Greeter.definition().routes

    assert {:ok, operation} = Capabilities.operation(route)

    assert operation == %{
             "kind" => "action",
             "signal_type" => "agent.greet",
             "target_id" => "actions/greet/v1",
             "target_version" => 1,
             "name" => "greet",
             "description" => "Record one greeting and prepare a reply.",
             "input_schema" =>
               Jidoka.Capabilities.Actions.Greet.authoring_contract()["input_schema"],
             "output_schema" =>
               Jidoka.Capabilities.Actions.Greet.authoring_contract()["output_schema"],
             "defaults" => %{},
             "priority" => 0
           }

    assert {:error, :invalid_agent_route} = Capabilities.operation(%{})
  end

  test "normalizes only declared input fields without creating input atoms" do
    definition = Greeter.definition()

    assert {:ok, %{message: "Hello"}} =
             Capabilities.normalize_agent_input(definition, "agent.greet", %{"message" => "Hello"})

    assert {:ok, %{message: "Hello"}} =
             Capabilities.normalize_agent_input(definition, "agent.greet", %{message: "Hello"})

    unknown = "unknown-#{System.unique_integer([:positive])}"
    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end

    assert {:error, {:unknown_agent_input, ^unknown}} =
             Capabilities.normalize_agent_input(definition, "agent.greet", %{unknown => true})

    assert {:error, :unknown_signal_type} =
             Capabilities.normalize_agent_input(definition, "agent.missing", %{})

    assert {:error, :invalid_agent_input} =
             Capabilities.normalize_agent_input(definition, "agent.greet", :invalid)

    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
  end

  test "rejects non-definitions and authored topology" do
    assert {:error, :invalid_agent_definition_document} = Capabilities.decode_agent(:invalid)
    assert {:error, :invalid_agent_definition} = Capabilities.encode_agent(%{})

    definition = Greeter.definition()
    topology = %{agents: [%{name: "child"}], connections: []}

    assert {:error, :agent_topology_not_supported} =
             Capabilities.encode_agent(%{definition | topology: topology})

    assert {:error, :agent_topology_not_supported} =
             Capabilities.decode_agent(%{
               "type" => "jido.agent.definition",
               "vsn" => 1,
               "definition" => %{"topology" => %{"agents" => [], "connections" => []}}
             })
  end

  test "returns a JSON-safe Agent state schema" do
    assert {:ok, schema} = Capabilities.json_schema(Greeter.definition())
    assert schema["type"] == "object"
    assert Jason.decode!(Jason.encode!(schema)) == schema
  end

  test "normalizes malformed route targets and schemas" do
    definition = Greeter.definition()

    unregistered = %{
      path: "agent.unregistered",
      handler: %{kind: :action, target: String},
      defaults: %{}
    }

    assert {:error, _reason} = Capabilities.operation(unregistered)

    missing_schema = %{path: "agent.missing-schema", handler: %{target: String}}

    assert {:error, :invalid_capability_target} =
             Capabilities.normalize_agent_input(
               %{definition | routes: [missing_schema]},
               "agent.missing-schema",
               %{}
             )

    invalid_route = %{path: "agent.invalid", handler: %{}}

    assert {:error, :invalid_agent_route} =
             Capabilities.normalize_agent_input(
               %{definition | routes: [invalid_route]},
               "agent.invalid",
               %{}
             )

    invalid_schema = %{
      path: "agent.invalid-schema",
      handler: %{target: JidokaTest.InvalidSchemaCapability}
    }

    assert {:module, JidokaTest.InvalidSchemaCapability} =
             Code.ensure_loaded(JidokaTest.InvalidSchemaCapability)

    assert {:error, :invalid_agent_input_schema} =
             Capabilities.normalize_agent_input(
               %{definition | routes: [invalid_schema]},
               "agent.invalid-schema",
               %{}
             )
  end

  test "passes plain malformed definition documents to the authoring decoder" do
    assert {:error, _reason} = Capabilities.decode_agent(%{})
  end

  test "rejects unknown and malformed stored capability keys" do
    assert {:ok, document} = Capabilities.encode_agent(Greeter.definition())

    unknown =
      put_in(
        document,
        ["definition", "routes", Access.at(0), "handler", "target"],
        %{"id" => "actions/not-curated", "vsn" => 1}
      )

    malformed =
      put_in(
        document,
        ["definition", "routes", Access.at(0), "handler", "target"],
        %{"id" => "actions/greet/v1", "vsn" => "1"}
      )

    assert {:error, _reason} = Capabilities.decode_agent(unknown)
    assert {:error, _reason} = Capabilities.decode_agent(malformed)
  end
end
