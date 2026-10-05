defmodule Jidoka.Actions.Greet do
  @moduledoc "Updates one greeter Agent after it receives a greeting."

  use Jido.Action,
    name: "greet",
    description: "Record one greeting and prepare a reply.",
    schema: Zoi.object(%{message: Zoi.string()})

  @impl true
  def run(%{message: message}, context) do
    state = context.agent_state
    data = state.data
    label = Map.fetch!(data, "label")
    greetings = Map.fetch!(data, "greetings")

    {:ok,
     %{
       state
       | data:
           data
           |> Map.put("greetings", greetings + 1)
           |> Map.put("last_message", message)
           |> Map.put("last_response", "Hello from #{label}! You said: #{message}")
     }}
  end
end
