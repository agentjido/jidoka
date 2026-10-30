defmodule Jidoka.CapabilitiesTest do
  use ExUnit.Case, async: true

  alias Jidoka.Capabilities
  alias Jidoka.Capabilities.Actions.{Add, Greet, Increment, Multiply, ResetCounter}

  @registrations [
    {"actions/add/v1", Add},
    {"actions/greet/v1", Greet},
    {"actions/increment/v1", Increment},
    {"actions/multiply/v1", Multiply},
    {"actions/reset-counter/v1", ResetCounter}
  ]

  test "Capabilities owns the complete Authoring Catalog" do
    registry = Jidoka.Capabilities.Catalog.registry()

    assert {:ok, Jidoka.Capabilities.Agents.Greeter} =
             Jido.Authoring.Registry.resolve(
               registry,
               {"jidoka/agents/greeter", 1},
               :agent
             )

    assert {:ok, Jido.AI.Reasoning.ReAct} =
             Jido.Authoring.Registry.resolve(
               registry,
               {"jido.ai/reasoning/react", 1},
               :flow
             )

    assert {:ok, Jido.AI.Agent.Plugin} =
             Jido.Authoring.Registry.resolve(
               registry,
               {"jido.ai/agent", 1},
               :plugin
             )

    assert Jason.decode!(Jason.encode!(Capabilities.references())) == Capabilities.references()
  end

  test "the library includes package capabilities, Skills, and profiles" do
    web_fetch = Jido.Browser.Actions.WebFetch.__jido_authoring__()
    web_fetch_id = web_fetch.id
    web_fetch_vsn = web_fetch.vsn

    assert %{
             "id" => ^web_fetch_id,
             "vsn" => ^web_fetch_vsn,
             "kind" => "action",
             "assignable_to_agent" => true
           } = Enum.find(Capabilities.library(), &(&1["id"] == web_fetch.id))

    assert %{
             "id" => "skills/web-browsing",
             "vsn" => 1,
             "kind" => "skill",
             "name" => "web-browsing",
             "assignable_to_agent" => true
           } = Enum.find(Capabilities.library(), &(&1["id"] == "skills/web-browsing"))

    assert %{
             "id" => "profiles/web-browsing",
             "vsn" => 1,
             "kind" => "profile",
             "name" => "Web browsing",
             "assignable_to_agent" => true
           } = Enum.find(Capabilities.library(), &(&1["id"] == "profiles/web-browsing"))

    assert Jason.decode!(Jason.encode!(Capabilities.library())) == Capabilities.library()
    assert Jidoka.capabilities() == Capabilities.library()
  end

  test "library resolution accepts latest and exact capability references" do
    manifest = Jido.Browser.Actions.WebFetch.__jido_authoring__()
    manifest_vsn = manifest.vsn

    assert {:ok, %{kind: :action, target: Jido.Browser.Actions.WebFetch, vsn: ^manifest_vsn}} =
             Capabilities.resolve(manifest.id)

    assert {:ok, %{kind: :action, target: Jido.Browser.Actions.WebFetch}} =
             Capabilities.resolve(%{"id" => manifest.id, "vsn" => manifest.vsn})

    assert {:error, {:unknown_capability, "missing/capability"}} =
             Capabilities.resolve("missing/capability")
  end

  test "the Catalog builds the AI Agent document with its Plugin callback" do
    assert {:ok, document} =
             Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: "jido",
               name: "Jido",
               model: "openai:gpt-6.1-sol"
             })

    assert {:ok, %Jido.Agent{}} = Capabilities.decode_agent(document["definition"])
  end

  test "the Catalog lists the predefined Agent definitions" do
    assert Enum.map(Capabilities.agent_definitions(), & &1["id"]) == [
             "jidoka/agents/counter",
             "jidoka/agents/greeter",
             "jidoka/agents/react"
           ]
  end

  test "trusted entries can be added without changing an existing reference" do
    library = start_supervised!({Jidoka.Capabilities.Catalog, name: nil})
    entry = %{{"jidoka/keys/generated-tag", 1} => {:atom, :generated_tag}}

    assert Capabilities.revision(library) == 0
    assert :ok = Capabilities.register(entry, library)
    assert Capabilities.revision(library) == 1

    assert {:ok, :generated_tag} =
             Jido.Authoring.Registry.resolve(
               Jidoka.Capabilities.Catalog.registry(library),
               {"jidoka/keys/generated-tag", 1},
               :atom
             )

    assert %{
             "id" => "jidoka/keys/generated-tag",
             "vsn" => 1,
             "kind" => "atom"
           } in Capabilities.references(library)

    assert :ok = Capabilities.register(entry, library)
    assert Capabilities.revision(library) == 1

    assert {:error, {:capability_entry_conflict, {"jidoka/keys/generated-tag", 1}}} =
             Capabilities.register(
               %{{"jidoka/keys/generated-tag", 1} => {:atom, :different_generated_tag}},
               library
             )
  end

  test "dynamic entries must implement the contract for their kind" do
    library = start_supervised!({Jidoka.Capabilities.Catalog, name: nil})

    assert {:error,
            {:invalid_capability_target, {"actions/generated-invalid", 1},
             %Jido.Action.Error.ConfigurationError{}}} =
             Capabilities.register(
               %{{"actions/generated-invalid", 1} => {:action, String}},
               library
             )

    assert {:error,
            {:invalid_capability_target, {"schemas/generated-invalid", 1}, :expected_zoi_schema}} =
             Capabilities.register(
               %{{"schemas/generated-invalid", 1} => {:schema, %{}}},
               library
             )

    assert {:error,
            {:invalid_capability_target, {"generated/invalid-entry", 1},
             :invalid_capability_entry}} =
             Capabilities.register(%{{"generated/invalid-entry", 1} => :invalid}, library)

    assert Capabilities.revision(library) == 0
    assert Process.alive?(library)
  end

  test "the registry rejects invalid entry containers and target kinds" do
    library = start_supervised!({Jidoka.Capabilities.Catalog, name: nil})

    assert {:error, :invalid_capability_entries} =
             Jidoka.Capabilities.Catalog.register([:invalid], library)

    assert is_map(Jidoka.Capabilities.Catalog.default_entries())

    invalid_entries = [
      %{{"invalid/atom", 1} => {:atom, nil}},
      %{{"invalid/kind", 1} => {:unknown, :target}},
      %{{"invalid/agent", 1} => {:agent, JidokaTest.CapabilityWithoutDefinition}},
      %{{"invalid/agent-value", 1} => {:agent, JidokaTest.CapabilityInvalidDefinition}},
      %{{"invalid/agent-struct", 1} => {:agent, JidokaTest.CapabilityFalseDefinition}},
      %{{"invalid/agent-raise", 1} => {:agent, JidokaTest.CapabilityRaisingDefinition}},
      %{{"invalid/agent-throw", 1} => {:agent, JidokaTest.CapabilityThrowingDefinition}},
      %{{"invalid/plugin", 1} => {:plugin, String}},
      %{{"invalid/profile", 1} => {:profile, String}},
      %{{"invalid/skill", 1} => {:skill, String}}
    ]

    for entries <- invalid_entries do
      assert {:error, {:invalid_capability_target, _reference, _reason}} =
               Jidoka.Capabilities.Catalog.register(entries, library)
    end

    assert Jidoka.Capabilities.revision(library) == 0
  end

  test "registry initialization fails when a module target is unavailable" do
    target = Module.concat(JidokaTest, MissingCapabilityTarget)
    previous = Process.flag(:trap_exit, true)
    on_exit(fn -> Process.flag(:trap_exit, previous) end)

    assert {:error, {:capability_target_unavailable, {"missing/agent", 1}, _reason}} =
             Jidoka.Capabilities.Catalog.start_link(
               name: nil,
               entries: %{{"missing/agent", 1} => {:agent, target}}
             )
  end

  test "stable IDs resolve to the product Action modules" do
    for {id, module} <- @registrations do
      assert {:ok, ^module} = Capabilities.fetch(id)
      assert :ok = Jido.Instruction.validate(module)
    end
  end

  test "entries are JSON-safe Action descriptions" do
    entries = Capabilities.entries()
    greet = Enum.find(entries, &(&1["id"] == "actions/greet/v1"))
    requirements = Greet.state_requirements()

    assert Jason.decode!(Jason.encode!(entries)) == entries

    assert greet ==
             Greet.authoring_contract()
             |> Map.put("id", "actions/greet/v1")
             |> Map.put("state_requirements", requirements)

    assert %{
             "id" => "actions/greet/v1",
             "vsn" => 1,
             "kind" => "action",
             "name" => "greet",
             "description" => "Record one greeting and prepare a reply.",
             "input_schema" => %{
               "type" => "object",
               "properties" => %{"message" => %{"type" => "string"}},
               "required" => ["message"]
             },
             "output_schema" => %{"type" => "object"},
             "state_requirements" => ^requirements
           } = greet

    refute Enum.any?(entries, &Map.has_key?(&1, "state_schema"))

    assert {:ok, ^requirements} = Capabilities.state_requirements("actions/greet/v1")
  end

  test "defaults map only supplied JSON keys without requiring complete input" do
    assert {:ok, %{}} = Capabilities.normalize_defaults("actions/greet/v1", %{})

    assert {:ok, %{message: "Hello"}} =
             Capabilities.normalize_defaults("actions/greet/v1", %{"message" => "Hello"})

    assert {:error, {:unknown_action_input, :defaults, "unknown"}} =
             Capabilities.normalize_defaults("actions/greet/v1", %{"unknown" => true})

    assert {:error, {:invalid_action_input, :defaults, :amount, _reason}} =
             Capabilities.normalize_defaults("actions/increment/v1", %{"amount" => "three"})
  end

  test "input overrides defaults and validates through the Action" do
    assert {:ok, %{amount: 3}} =
             Capabilities.normalize_input(
               "actions/increment/v1",
               %{"amount" => 3},
               %{"amount" => 2}
             )

    assert {:ok, %{amount: 2}} =
             Capabilities.normalize_input("actions/increment/v1", %{}, %{"amount" => 2})

    assert {:error, _reason} =
             Capabilities.normalize_input(
               "actions/increment/v1",
               %{"amount" => "three"},
               %{}
             )
  end

  test "an unknown ID does not create an atom" do
    unknown = "actions/unknown-#{System.unique_integer([:positive])}/v1"

    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
    assert {:error, {:unknown_action, ^unknown}} = Capabilities.fetch(unknown)

    assert {:error, {:unknown_action, ^unknown}} =
             Capabilities.normalize_input(unknown, %{}, %{})

    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
  end

  test "the product Actions update string-key Agent state" do
    greeter = %{
      data: %{
        "label" => "Alice",
        "greetings" => 0,
        "last_message" => nil,
        "last_response" => nil
      }
    }

    assert {:ok,
            %{
              data: %{
                "greetings" => 1,
                "last_message" => "Hi",
                "last_response" => "Hello from Alice! You said: Hi"
              }
            }} = Greet.run(%{message: "Hi"}, %{agent_state: greeter})

    counter = %{data: %{"count" => 4, "last_change" => 0}}

    assert {:ok, %{data: %{"count" => 7, "last_change" => 3}}} =
             Increment.run(%{amount: 3}, %{agent_state: counter})

    assert {:ok, %{data: %{"count" => 0, "last_change" => -4}}} =
             ResetCounter.run(%{}, %{agent_state: counter})
  end

  test "the arithmetic tool Actions return JSON-safe values without Agent state" do
    assert {:ok, %{value: 7}} = Add.run(%{left: 3, right: 4}, %{})
    assert {:ok, %{value: 12}} = Multiply.run(%{left: 3, right: 4}, %{})

    assert {:ok,
            %{
              action_id: "actions/add/v1",
              state_before: %{},
              state_after: %{},
              output: %{value: 7}
            }} = Capabilities.test_run("actions/add/v1", %{"left" => 3, "right" => 4}, %{})
  end

  test "the public test runner returns explicit in-memory state before and after" do
    assert {:ok,
            %{
              action_id: "actions/increment/v1",
              state_before: %{"count" => 4},
              state_after: %{"count" => 7, "last_change" => 3}
            }} = Capabilities.test_run("actions/increment/v1", %{"amount" => 3}, %{"count" => 4})

    assert {:error, _reason} =
             Capabilities.test_run(
               "actions/increment/v1",
               %{"amount" => "three"},
               %{"count" => 4}
             )
  end

  test "Action discovery and input normalization reject malformed callers" do
    assert {:ok, %{"id" => "actions/greet/v1"}} =
             Capabilities.describe("actions/greet/v1")

    assert {:error, :invalid_action_test_input} =
             Capabilities.test_run("actions/greet/v1", [], %{})

    assert {:error, {:invalid_action_input, :defaults, []}} =
             Capabilities.normalize_defaults("actions/greet/v1", [])

    assert {:error, {:invalid_action_input, :input, []}} =
             Capabilities.normalize_input("actions/greet/v1", [], %{})

    assert {:error, {:duplicate_action_input, :input, "message"}} =
             Capabilities.normalize_input(
               "actions/greet/v1",
               %{"message" => "one", message: "two"},
               %{}
             )
  end

  test "declared state requirements cover each Action execution" do
    cases = [
      {Greet, %{message: "Hi"}, %{"label" => "Alice", "greetings" => 0}},
      {Increment, %{amount: 3}, %{"count" => 4}},
      {ResetCounter, %{}, %{"count" => 4}}
    ]

    for {module, input, initial_data} <- cases do
      requirements = module.state_requirements()
      assert Enum.sort(Map.keys(initial_data)) == Enum.sort(Map.keys(requirements["reads"]))

      assert {:ok, %{data: next_data}} =
               module.run(input, %{agent_state: %{data: initial_data}})

      changed_fields =
        initial_data
        |> Map.keys()
        |> Kernel.++(Map.keys(next_data))
        |> Enum.uniq()
        |> Enum.filter(&(initial_data[&1] !== next_data[&1]))

      assert Enum.all?(changed_fields, &Map.has_key?(requirements["writes"], &1))

      for {field, types} <- requirements["writes"] do
        assert Map.has_key?(next_data, field)
        assert json_type?(next_data[field], types)
      end
    end
  end

  defp json_type?(value, types) when is_integer(value),
    do: "integer" in types or "number" in types

  defp json_type?(value, types) when is_float(value), do: "number" in types
  defp json_type?(value, types) when is_binary(value), do: "string" in types
  defp json_type?(value, types) when is_boolean(value), do: "boolean" in types
  defp json_type?(nil, types), do: "null" in types
  defp json_type?(value, types) when is_list(value), do: "array" in types
  defp json_type?(value, types) when is_map(value), do: "object" in types
  defp json_type?(_value, _types), do: false
end
