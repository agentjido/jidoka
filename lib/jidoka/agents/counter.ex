defmodule Jidoka.Agents.Counter do
  @moduledoc "The trusted Agent module for JSON-authored counter definitions."

  use Jido.Agent,
    name: "jidoka_counter",
    description: "A JSON-authored counter.",
    id: "jidoka/agents/counter",
    vsn: 1

  state do
    schema(
      Zoi.object(%{
        data:
          Zoi.object(%{
            "label" => Zoi.string(),
            "count" => Zoi.integer(),
            "last_change" => Zoi.integer()
          })
      })
    )

    initial_state(%{
      data: %{
        "label" => "Counter",
        "count" => 0,
        "last_change" => 0
      }
    })
  end

  routes do
    signal_source("/jidoka/agents/counter")
    route("counter.increment", Jidoka.Actions.Increment, defaults: %{amount: 2})
    route("counter.reset", Jidoka.Actions.ResetCounter)
  end
end
