defmodule Jidoka.Actions.Greet do
  @moduledoc "A basic Action shared by the fixed topology members."

  use Jido.Action,
    name: "greet",
    description: "Records a message and returns an Agent-specific greeting.",
    schema: Zoi.object(%{message: Zoi.string()})

  @impl Jido.Action
  def run(%{message: message}, %{agent_state: state}) do
    response = "#{state.display_name} heard: #{message}"

    {:ok,
     %{
       state
       | handled_count: state.handled_count + 1,
         last_message: message,
         last_response: response
     }}
  end
end
