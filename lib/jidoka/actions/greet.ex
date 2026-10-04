defmodule Jidoka.Actions.Greet do
  @moduledoc "Updates one greeter Agent after it receives a greeting."

  use Jido.Action,
    name: "jidoka_greet",
    schema: Zoi.object(%{message: Zoi.string()})

  @impl true
  def run(%{message: message}, context) do
    state = context.agent_state

    {:ok,
     %{
       state
       | greetings: state.greetings + 1,
         last_message: message,
         last_response: "Hello from #{state.label}! You said: #{message}"
     }}
  end
end
