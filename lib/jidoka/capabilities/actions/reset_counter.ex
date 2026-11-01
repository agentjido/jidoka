defmodule Jidoka.Capabilities.Actions.ResetCounter do
  @moduledoc "Resets one counter Agent."

  use Jido.Action,
    name: "reset_counter",
    description: "Reset a counter to zero.",
    schema: Zoi.object(%{})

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
  def run(_params, context) do
    state = context.agent_state
    data = state.data
    count = Map.fetch!(data, "count")

    {:ok,
     %{
       state
       | data:
           data
           |> Map.put("count", 0)
           |> Map.put("last_change", -count)
     }}
  end
end
