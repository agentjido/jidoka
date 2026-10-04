defmodule Jidoka.Actions.Increment do
  @moduledoc "Adds one amount to a counter Agent."

  use Jido.Action,
    name: "jidoka_increment",
    schema: Zoi.object(%{amount: Zoi.integer() |> Zoi.default(1)})

  @impl true
  def run(%{amount: amount}, context) do
    state = context.agent_state
    {:ok, %{state | count: state.count + amount, last_change: amount}}
  end
end
