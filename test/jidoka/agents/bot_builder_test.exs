defmodule Jidoka.Agents.BotBuilderTest do
  use Jidoka.StorageCase, async: false

  test "lists only ready AI definitions and assignable Catalog choices" do
    options = Jidoka.bot_builder_options()

    assert Enum.map(options["definitions"], & &1["id"]) == ["jidoka/agents/react"]
    assert Enum.all?(options["definitions"], & &1["readiness"]["available"])

    assert Enum.any?(options["capabilities"], &(&1["id"] == "actions/greet/v1"))
    assert Enum.all?(options["capabilities"], & &1["assignable_to_agent"])
    refute Enum.any?(options["capabilities"], &(&1["kind"] == "schema"))
    assert options["desired_states"] == ["disabled", "enabled"]
    assert options["activations"] == ["lazy", "eager"]
  end

  test "creates one disabled lazy bot from trusted data" do
    id = "builder-bot-#{System.unique_integer([:positive])}"

    assert {:ok, agent} =
             Jidoka.create_bot(%{
               "id" => id,
               "name" => "Builder Bot",
               "description" => "Created from the Catalog.",
               "prompt" => "Help the operator with short answers.",
               "model" => "openai:gpt-6.1-sol",
               "definition_id" => "jidoka/agents/react#1",
               "capabilities" => ["actions/greet/v1#1"],
               "desired_state" => "disabled",
               "activation" => "lazy"
             })

    assert agent.id == id
    assert agent.name == "Builder Bot"
    refute agent.stored.enabled
    assert agent.stored.activation == :lazy
    assert agent.stored.provisioning_status == :ready

    config =
      get_in(agent.stored.document, [
        "definition",
        "definition",
        "plugins",
        Access.at(0),
        "data",
        "config"
      ])

    assert config["model"] == "openai:gpt-6.1-sol"
    assert config["instructions"] == "Help the operator with short answers."

    tools =
      get_in(agent.stored.document, [
        "definition",
        "definition",
        "plugins",
        Access.at(0),
        "data",
        "tools"
      ])

    assert %{"id" => "actions/greet/v1", "vsn" => 1} in tools
  end

  test "returns field-safe errors before it writes invalid data" do
    unknown = "unknown-capability-#{System.unique_integer([:positive])}"
    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end

    assert {:error, %{code: :invalid_bot, fields: fields}} =
             Jidoka.create_bot(%{
               "id" => "Not valid",
               "name" => "",
               "description" => String.duplicate("d", 501),
               "prompt" => "",
               "model" => "missing-model-separator",
               "definition_id" => "missing/agent",
               "capabilities" => [unknown],
               "desired_state" => "maybe",
               "activation" => "sometimes"
             })

    assert Map.keys(fields) |> Enum.sort() ==
             ~w(activation capabilities definition_id description desired_state id model name prompt)

    assert {:ok, agents} = Jidoka.list_agents()
    refute Enum.any?(agents, &(&1.id == "Not valid"))
    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
  end

  test "rejects unknown transport fields" do
    assert {:error, %{code: :invalid_bot, fields: %{"base" => [_message]}}} =
             Jidoka.create_bot(%{"id" => "bot", "module" => "Elixir.String"})
  end
end
