defmodule Jidoka.Capabilities.Actions.Greet do
  @moduledoc "Updates one greeter Agent after it receives a greeting."

  use Jido.Action,
    name: "greet",
    description: "Record one greeting and prepare a reply.",
    schema: Zoi.object(%{message: Zoi.string()})

  @doc "Declares the Agent state fields this Action reads and writes."
  def workbench_testable?, do: true

  def state_requirements do
    %{
      "reads" => %{
        "label" => ["string"],
        "greetings" => ["integer"]
      },
      "writes" => %{
        "greetings" => ["integer"],
        "last_message" => ["string"],
        "last_response" => ["string"]
      },
      "write_refinements" => %{"greetings" => ["minimum", "exclusiveMinimum"]}
    }
  end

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
