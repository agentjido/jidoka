defmodule Jidoka.CapabilitiesTest do
  use ExUnit.Case, async: true

  alias Jidoka.Capabilities
  alias Jidoka.Capabilities.Actions.{Add, Greet, Increment, Multiply, ResetCounter}
  alias Jidoka.Capabilities.Manifest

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
             Jido.Catalog.resolve(
               registry,
               {"jidoka/agents/greeter", 1}
             )

    assert {:ok, Jido.AI.Reasoning.ReAct} =
             Jido.Catalog.resolve(
               registry,
               {"jido.ai/reasoning/react", 1}
             )

    assert {:ok, Jido.AI.Agent.Plugin} =
             Jido.Catalog.resolve(
               registry,
               {"jido.ai/agent", 1}
             )

    assert Jason.decode!(Jason.encode!(Capabilities.references())) == Capabilities.references()
  end

  test "the library includes package capabilities, Skills, and profiles" do
    web_fetch =
      Enum.find(
        List.wrap(Jido.Browser.Actions.WebFetch.__jido_catalog_manifest__()),
        &(&1.target == Jido.Browser.Actions.WebFetch)
      )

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

  test "every curated entry has a JSON-safe typed manifest and current readiness" do
    manifests = Capabilities.library()

    assert length(manifests) == length(Jidoka.Capabilities.Catalog.entries())

    for manifest <- manifests do
      assert manifest["key"] == %{"id" => manifest["id"], "vsn" => manifest["vsn"]}
      assert is_binary(manifest["label"])
      assert manifest["label"] != ""
      assert is_list(manifest["tags"])
      assert manifest["readiness"]["status"] in ["ready", "unavailable"]
      assert is_boolean(manifest["readiness"]["available"])
      assert is_list(manifest["readiness"]["reasons"])
      assert is_nil(manifest["input_schema"]) or is_map(manifest["input_schema"])
      assert is_nil(manifest["output_schema"]) or is_map(manifest["output_schema"])
    end

    assert Jason.decode!(Jason.encode!(manifests)) == manifests

    assert {:ok, greet} = Jidoka.capability("actions/greet/v1")
    assert greet["input_schema"] == Greet.authoring_contract()["input_schema"]
    assert greet["output_schema"] == Greet.authoring_contract()["output_schema"]

    assert {:ok, %{"available" => true, "reasons" => [], "status" => "ready"}} =
             Jidoka.capability_readiness("actions/greet/v1")
  end

  test "readiness explains an unavailable trusted dependency" do
    missing = Module.concat(JidokaTest, MissingManifestDependency)

    assert {:ok, manifest} =
             Manifest.new(
               {"tests/actions/unavailable", 1},
               {:action, Greet},
               requirements: [{:module, missing}]
             )

    catalog =
      start_supervised!(
        Supervisor.child_spec(
          {Jidoka.Capabilities.Catalog,
           name: nil, entries: %{{"tests/actions/unavailable", 1} => manifest}},
          id: {:unavailable_capability_catalog, make_ref()}
        )
      )

    assert [public] = Capabilities.library(catalog)
    assert public["assignable_to_agent"]

    assert public["readiness"] == %{
             "available" => false,
             "status" => "unavailable",
             "reasons" => [
               %{"code" => "module_unavailable", "dependency" => inspect(missing)}
             ]
           }

    assert {:ok, Greet} =
             Jido.Catalog.resolve(
               Jidoka.Capabilities.Catalog.registry(catalog),
               {"tests/actions/unavailable", 1}
             )

    assert {:error,
            {:capability_unavailable, {"tests/actions/unavailable", 1},
             [%{"code" => "module_unavailable"}]}} =
             Jidoka.Capabilities.AgentSelection.apply(
               Jidoka.Capabilities.Agents.React.definition(),
               [{"tests/actions/unavailable", 1}],
               catalog
             )
  end

  test "library resolution accepts latest and exact capability references" do
    manifest =
      Enum.find(
        List.wrap(Jido.Browser.Actions.WebFetch.__jido_catalog_manifest__()),
        &(&1.target == Jido.Browser.Actions.WebFetch)
      )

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

  test "the Catalog is immutable after startup" do
    refute function_exported?(Capabilities, :register, 2)
    refute function_exported?(Capabilities, :revision, 1)
    refute function_exported?(Jidoka.Capabilities.Catalog, :register, 2)
    refute function_exported?(Jidoka.Capabilities.Catalog, :revision, 1)

    assert {:ok, JidokaTest.Actions.VersionedTwo} =
             Jidoka.Capabilities.Catalog.resolve(
               "tests/actions/versioned",
               2,
               :action
             )
  end

  test "compile-selected entries remain decodable after a Catalog restart" do
    document = JidokaTest.AgentDocuments.scheduler_counter("restart-catalog", "Restart")
    entries = Jidoka.Capabilities.Catalog.default_entries()

    child =
      Supervisor.child_spec(
        {Jidoka.Capabilities.Catalog, name: nil, entries: entries},
        id: {:capability_catalog, make_ref()}
      )

    catalog = start_supervised!(child)
    assert {:ok, %Jido.Agent{}} = Capabilities.decode_agent(document["definition"], catalog)

    assert :ok = stop_supervised(child.id)
    restarted_catalog = start_supervised!(child)

    assert {:ok, %Jido.Agent{}} =
             Capabilities.decode_agent(document["definition"], restarted_catalog)
  end

  test "Catalog startup validates entry containers and target contracts" do
    previous = Process.flag(:trap_exit, true)
    on_exit(fn -> Process.flag(:trap_exit, previous) end)

    assert {:error, :invalid_capability_entries} =
             Jidoka.Capabilities.Catalog.start_link(name: nil, entries: [:invalid])

    assert {:error,
            {:invalid_capability_target, {"actions/invalid-workbench", 1},
             :invalid_action_state_requirements}} =
             Jidoka.Capabilities.Catalog.start_link(
               name: nil,
               entries: %{
                 {"actions/invalid-workbench", 1} =>
                   {:action, JidokaTest.Actions.InvalidWorkbenchDeclaration}
               }
             )

    invalid_entries = [
      %{{"actions/generated-invalid", 1} => {:action, String}},
      %{{"schemas/generated-invalid", 1} => {:schema, %{}}},
      %{{"generated/invalid-entry", 1} => :invalid},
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
               Jidoka.Capabilities.Catalog.start_link(name: nil, entries: entries)
    end
  end

  test "Catalog startup rejects a malformed typed manifest" do
    assert {:ok, manifest} =
             Manifest.new({"tests/actions/greet", 1}, {:action, Greet})

    malformed = %{manifest | label: "Forged label"}
    previous = Process.flag(:trap_exit, true)
    on_exit(fn -> Process.flag(:trap_exit, previous) end)

    assert {:error, {:invalid_capability_manifest, {"tests/actions/greet", 1}, :metadata}} =
             Jidoka.Capabilities.Catalog.start_link(
               name: nil,
               entries: %{{"tests/actions/greet", 1} => malformed}
             )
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

  test "Action APIs keep exact versions and use the latest version for an ID" do
    id = "tests/actions/versioned"

    assert {:ok, JidokaTest.Actions.VersionedOne} = Capabilities.fetch({id, 1})

    assert {:ok, JidokaTest.Actions.VersionedTwo} =
             Capabilities.fetch(%{"id" => id, "vsn" => 2})

    assert {:ok, JidokaTest.Actions.VersionedTwo} = Capabilities.fetch(id)
    assert {:ok, %{"id" => ^id, "vsn" => 1}} = Capabilities.describe({id, 1})
    assert {:ok, %{"id" => ^id, "vsn" => 2}} = Capabilities.describe(id)

    assert {:error, {:unknown_action_input, :input, "delay_ms"}} =
             Capabilities.normalize_input({id, 1}, %{"delay_ms" => 0, "value" => 7}, %{})

    assert {:ok, %{delay_ms: 0, value: 7}} =
             Capabilities.normalize_input(id, %{"value" => 7}, %{})

    assert {:ok,
            %{
              action_id: ^id,
              action_version: 1,
              output: %{value: 7, version: 1}
            }} = Capabilities.test_run({id, 1}, %{"value" => 7}, %{})

    assert {:ok,
            %{
              action_id: ^id,
              action_version: 2,
              output: %{value: 7, version: 2}
            }} = Capabilities.test_run(id, %{"value" => 7}, %{})
  end

  test "the workbench runner rejects undeclared and effectful Actions" do
    browser_action =
      Enum.find(
        List.wrap(Jido.Browser.Actions.WebFetch.__jido_catalog_manifest__()),
        &(&1.target == Jido.Browser.Actions.WebFetch)
      )

    assert {:ok,
            %{
              "workbench_testable" => false,
              "state_requirements" => %{
                "reads" => %{},
                "writes" => %{},
                "write_refinements" => %{}
              }
            }} = Capabilities.describe(browser_action.id)

    assert {:error, :action_not_workbench_testable} =
             Capabilities.test_run(browser_action.id, %{}, %{})

    assert {:error, {:action_test_effects_not_supported, 1}} =
             Capabilities.test_run(
               {"tests/actions/arm-schedule", 1},
               %{"generation" => 1, "amount" => 2},
               %{}
             )
  end

  test "the workbench runner applies a bounded timeout" do
    assert {:error, %Jido.Error.TimeoutError{timeout: 1}} =
             Capabilities.test_run(
               "tests/actions/versioned",
               %{"delay_ms" => 50, "value" => 7},
               %{},
               timeout: 1
             )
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
             |> Map.put("workbench_testable", true)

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
             "state_requirements" => ^requirements,
             "workbench_testable" => true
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
              action_version: 1,
              state_before: %{},
              state_after: %{},
              output: %{value: 7}
            }} = Capabilities.test_run("actions/add/v1", %{"left" => 3, "right" => 4}, %{})
  end

  test "the public test runner returns explicit in-memory state before and after" do
    assert {:ok,
            %{
              action_id: "actions/increment/v1",
              action_version: 1,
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
