defmodule Jidoka.Actions.ResetCounter do
  @moduledoc "Resets one counter Agent."

  use Jido.Action,
    name: "jidoka_reset_counter",
    schema: Zoi.object(%{})

  @impl true
  def run(_params, context) do
    state = context.agent_state
    {:ok, %{state | count: 0, last_change: -state.count}}
  end
end
