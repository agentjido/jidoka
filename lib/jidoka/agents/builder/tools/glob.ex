defmodule Jidoka.Agents.Builder.Tools.Glob do
  @moduledoc "List files in the workspace that match a glob such as lib/**/*.ex."

  alias Jido.Joi
  alias Jido.Realm.Coding
  alias Jidoka.Agents.Builder.Tools

  use Jido.Action,
    id: "jidoka/agents/builder/glob",
    name: "glob",
    description: "List files in the workspace that match a glob such as lib/**/*.ex.",
    schema:
      Joi.object(
        %{
          path: Joi.string() |> Joi.optional(),
          pattern: Joi.string(),
          limit: Joi.integer() |> Joi.min(1) |> Joi.max(100) |> Joi.optional()
        },
        unrecognized_keys: :error
      )

  @impl true
  def run(params, context), do: Tools.run(Coding.Glob, params, context)
end
