defmodule Jidoka.Topology.Member do
  @moduledoc "The shared core Agent type for the first fixed topology members."

  use Jido.Agent, name: "jidoka_topology_member"

  agent do
    schema(
      Zoi.object(%{
        display_name: Zoi.string(),
        handled_count: Zoi.integer() |> Zoi.min(0) |> Zoi.default(0),
        last_message: Zoi.string() |> Zoi.nullable() |> Zoi.default(nil),
        last_response: Zoi.string() |> Zoi.nullable() |> Zoi.default(nil)
      })
    )
  end

  routes do
    route("agent.greet", Jidoka.Actions.Greet)
  end
end
