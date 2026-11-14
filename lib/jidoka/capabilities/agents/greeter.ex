defmodule Jidoka.Capabilities.Agents.Greeter do
  @moduledoc "The trusted Agent module for JSON-authored greeter examples."

  use Jido.Agent,
    name: "jidoka_greeter",
    description: "A JSON-authored greeter.",
    id: "jidoka/agents/greeter",
    vsn: 1

  state do
    schema Jido.Joi.object(%{
             data:
               Jido.Joi.object(%{
                 "label" => Jido.Joi.string(),
                 "greetings" => Jido.Joi.integer() |> Jido.Joi.min(0),
                 "last_message" => Jido.Joi.string() |> Jido.Joi.nullable(),
                 "last_response" => Jido.Joi.string() |> Jido.Joi.nullable()
               })
           })

    initial_state %{
      data: %{
        "label" => "Greeter",
        "greetings" => 0,
        "last_message" => nil,
        "last_response" => nil
      }
    }
  end

  routes do
    signal_source "/jidoka/agents/greeter"
    route "agent.greet", Jidoka.Capabilities.Actions.Greet
  end
end
