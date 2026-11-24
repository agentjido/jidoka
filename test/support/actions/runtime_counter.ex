defmodule JidokaTest.Actions.RuntimeCounter do
  @moduledoc false

  use Jido.Action,
    name: "runtime_counter",
    schema: Jido.Joi.object(%{"value" => Jido.Joi.integer()}),
    output_schema: Jido.Joi.object(%{count: Jido.Joi.integer()})

  @impl Jido.Action
  def run(%{"value" => value}, %{agent_state: state}) do
    {:ok, %{count: Map.get(state, :count, 0) + value}}
  end
end
