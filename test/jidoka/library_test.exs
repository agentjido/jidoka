defmodule Jidoka.LibraryTest do
  use ExUnit.Case, async: true

  alias Jidoka.Library
  alias Jidoka.Actions.{Add, Greet, Increment, Multiply, ResetCounter}

  @registrations [
    {"actions/add/v1", Add},
    {"actions/greet/v1", Greet},
    {"actions/increment/v1", Increment},
    {"actions/multiply/v1", Multiply},
    {"actions/reset-counter/v1", ResetCounter}
  ]

  test "the Library owns the complete Authoring Registry" do
    registry = Library.registry()

    assert {:ok, Jidoka.Agents.Greeter} =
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

    assert Jason.decode!(Jason.encode!(Library.references())) == Library.references()
  end

  test "the Library decodes the AI example with its Plugin callback" do
    document =
      "priv/actors/jido.json"
      |> File.read!()
      |> Jason.decode!()

    assert {:ok, %Jido.Agent{}} = Library.decode_agent(document["definition"])
  end

  test "trusted entries can be added without changing an existing reference" do
    library = start_supervised!({Library, name: nil})
    entry = %{{"jidoka/keys/generated-tag", 1} => {:atom, :generated_tag}}

    assert Library.revision(library) == 0
    assert :ok = Library.register(entry, library)
    assert Library.revision(library) == 1

    assert {:ok, :generated_tag} =
             Jido.Authoring.Registry.resolve(
               Library.registry(library),
               {"jidoka/keys/generated-tag", 1},
               :atom
             )

    assert %{
             "id" => "jidoka/keys/generated-tag",
             "vsn" => 1,
             "kind" => "atom"
           } in Library.references(library)

    assert :ok = Library.register(entry, library)
    assert Library.revision(library) == 1

    assert {:error, {:library_entry_conflict, {"jidoka/keys/generated-tag", 1}}} =
             Library.register(
               %{{"jidoka/keys/generated-tag", 1} => {:atom, :different_generated_tag}},
               library
             )
  end

  test "dynamic entries must implement the contract for their kind" do
    library = start_supervised!({Library, name: nil})

    assert {:error,
            {:invalid_library_target, {"actions/generated-invalid", 1},
             %Jido.Action.Error.ConfigurationError{}}} =
             Library.register(
               %{{"actions/generated-invalid", 1} => {:action, String}},
               library
             )

    assert {:error,
            {:invalid_library_target, {"schemas/generated-invalid", 1}, :expected_zoi_schema}} =
             Library.register(
               %{{"schemas/generated-invalid", 1} => {:schema, %{}}},
               library
             )

    assert {:error,
            {:invalid_library_target, {"generated/invalid-entry", 1}, :invalid_library_entry}} =
             Library.register(%{{"generated/invalid-entry", 1} => :invalid}, library)

    assert Library.revision(library) == 0
    assert Process.alive?(library)
  end

  test "stable IDs resolve to the product Action modules" do
    for {id, module} <- @registrations do
      assert {:ok, ^module} = Library.fetch(id)
      assert :ok = Jido.Instruction.validate(module)
    end
  end

  test "entries are JSON-safe Action descriptions" do
    entries = Library.entries()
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

    assert {:ok, ^requirements} = Library.state_requirements("actions/greet/v1")
  end

  test "defaults map only supplied JSON keys without requiring complete input" do
    assert {:ok, %{}} = Library.normalize_defaults("actions/greet/v1", %{})

    assert {:ok, %{message: "Hello"}} =
             Library.normalize_defaults("actions/greet/v1", %{"message" => "Hello"})

    assert {:error, {:unknown_action_input, :defaults, "unknown"}} =
             Library.normalize_defaults("actions/greet/v1", %{"unknown" => true})

    assert {:error, {:invalid_action_input, :defaults, :amount, _reason}} =
             Library.normalize_defaults("actions/increment/v1", %{"amount" => "three"})
  end

  test "input overrides defaults and validates through the Action" do
    assert {:ok, %{amount: 3}} =
             Library.normalize_input(
               "actions/increment/v1",
               %{"amount" => 3},
               %{"amount" => 2}
             )

    assert {:ok, %{amount: 2}} =
             Library.normalize_input("actions/increment/v1", %{}, %{"amount" => 2})

    assert {:error, _reason} =
             Library.normalize_input(
               "actions/increment/v1",
               %{"amount" => "three"},
               %{}
             )
  end

  test "an unknown ID does not create an atom" do
    unknown = "actions/unknown-#{System.unique_integer([:positive])}/v1"

    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
    assert {:error, {:unknown_action, ^unknown}} = Library.fetch(unknown)

    assert {:error, {:unknown_action, ^unknown}} =
             Library.normalize_input(unknown, %{}, %{})

    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
  end

  test "the product Actions update string-key Actor state" do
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

  test "the arithmetic tool Actions return JSON-safe values without Actor state" do
    assert {:ok, %{value: 7}} = Add.run(%{left: 3, right: 4}, %{})
    assert {:ok, %{value: 12}} = Multiply.run(%{left: 3, right: 4}, %{})

    assert {:ok,
            %{
              action_id: "actions/add/v1",
              state_before: %{},
              state_after: %{},
              output: %{value: 7}
            }} = Library.test_run("actions/add/v1", %{"left" => 3, "right" => 4}, %{})
  end

  test "the public test runner returns explicit in-memory state before and after" do
    assert {:ok,
            %{
              action_id: "actions/increment/v1",
              state_before: %{"count" => 4},
              state_after: %{"count" => 7, "last_change" => 3}
            }} = Library.test_run("actions/increment/v1", %{"amount" => 3}, %{"count" => 4})

    assert {:error, _reason} =
             Library.test_run("actions/increment/v1", %{"amount" => "three"}, %{"count" => 4})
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
