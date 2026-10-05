defmodule Jidoka.LibraryTest do
  use ExUnit.Case, async: true

  alias Jidoka.Library
  alias Jidoka.Actions.{Greet, Increment, ResetCounter}

  @registrations [
    {"actions/greet/v1", Greet},
    {"actions/increment/v1", Increment},
    {"actions/reset-counter/v1", ResetCounter}
  ]

  test "stable IDs resolve to the product Action modules" do
    for {id, module} <- @registrations do
      assert {:ok, ^module} = Library.fetch(id)
      assert :ok = Jido.Executable.validate(module)
    end
  end

  test "entries are JSON-safe Action descriptions" do
    entries = Library.entries()
    greet = Enum.find(entries, &(&1["id"] == "actions/greet/v1"))

    assert Jason.decode!(Jason.encode!(entries)) == entries
    assert greet == Map.put(Greet.to_json(), "id", "actions/greet/v1")

    assert %{
             "id" => "actions/greet/v1",
             "kind" => "action",
             "name" => "greet",
             "description" => "Record one greeting and prepare a reply.",
             "input_schema" => %{
               "type" => "object",
               "properties" => %{"message" => %{"type" => "string"}}
             },
             "output_schema" => nil
           } = greet

    refute Enum.any?(entries, &Map.has_key?(&1, "state_schema"))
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
end
