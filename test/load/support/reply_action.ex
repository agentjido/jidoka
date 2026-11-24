defmodule JidokaTest.Load.ReplyAction do
  @moduledoc false

  alias Jido.Joi
  alias JidokaTest.Load.Payload

  use Jido.Action,
    name: "load_reply",
    schema: Joi.object(%{input: Joi.string()}),
    output_schema: Joi.object(%{output: Joi.string(), state: Joi.map()})

  @impl true
  def run(%{input: input}, %{agent_state: %{completed: completed}}) do
    {:ok, %{output: Payload.reply(input), state: %{completed: completed + 1}}}
  end
end
