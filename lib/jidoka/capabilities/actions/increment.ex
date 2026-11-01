defmodule Jidoka.Capabilities.Actions.Increment do
  @moduledoc "Adds one amount to a counter Agent."

  use Jido.Action,
    name: "increment",
    description: "Add an integer amount to a counter.",
    schema: Zoi.object(%{amount: Zoi.integer() |> Zoi.default(1)})

  @doc "Declares the Agent state fields this Action reads and writes."
  def workbench_testable?, do: true

  def state_requirements do
    %{
      "reads" => %{"count" => ["integer"]},
      "writes" => %{"count" => ["integer"], "last_change" => ["integer"]},
      "write_refinements" => %{}
    }
  end

  @impl true
  def run(%{amount: amount}, context) do
    state = context.agent_state
    data = state.data
    count = Map.fetch!(data, "count")

    {:ok,
     %{
       state
       | data:
           data
           |> Map.put("count", count + amount)
           |> Map.put("last_change", amount)
     }}
  end
end
