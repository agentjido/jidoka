defmodule Jidoka.Actions.ResetCounter do
  @moduledoc "Resets one counter Agent."

  use Jido.Action,
    name: "reset_counter",
    description: "Reset a counter to zero.",
    schema: Zoi.object(%{})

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
