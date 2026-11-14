defmodule Jidoka.Capabilities.Agents.Counter do
  @moduledoc "The trusted Agent module for JSON-authored counter definitions."

  use Jido.Agent,
    name: "jidoka_counter",
    description: "A JSON-authored counter.",
    id: "jidoka/agents/counter",
    vsn: 1

  state do
    schema Jido.Joi.object(%{
             data:
               Jido.Joi.object(%{
                 "label" => Jido.Joi.string(),
                 "count" => Jido.Joi.integer(),
                 "last_change" => Jido.Joi.integer()
               })
           })

    initial_state %{
      data: %{
        "label" => "Counter",
        "count" => 0,
        "last_change" => 0
      }
    }
  end

  routes do
    signal_source "/jidoka/agents/counter"
    route "counter.increment", Jidoka.Capabilities.Actions.Increment, defaults: %{amount: 2}
    route "counter.reset", Jidoka.Capabilities.Actions.ResetCounter
  end
end
