defmodule JidokaTest.Load.ToolAction do
  @moduledoc false

  alias Jido.Joi
  alias JidokaTest.Load.Payload

  use Jido.Action,
    name: "load_tool",
    description: "Returns a fixed-size result for a load test.",
    schema: Joi.object(%{input: Joi.string()}),
    output_schema: Joi.object(%{data: Joi.string()})

  @impl true
  def run(%{input: input}, _context), do: {:ok, %{data: Payload.tool(input)}}
end
