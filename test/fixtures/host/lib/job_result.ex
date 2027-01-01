defmodule Pickle.JobResult do
  @moduledoc false

  use Jido.Action,
    name: "job_result",
    schema: Jido.Joi.object(%{input: Jido.Joi.string(), result: Jido.Joi.string()}),
    output_schema: Jido.Joi.object(%{output: Jido.Joi.string()})

  @impl true
  def run(%{result: result}, _context), do: {:ok, %{output: result}}
end
