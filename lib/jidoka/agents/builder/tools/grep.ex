defmodule Jidoka.Agents.Builder.Tools.Grep do
  @moduledoc "Find lines that contain the exact text. Returns the path, line number and line."

  alias Jido.Joi
  alias Jido.Realm.Coding
  alias Jidoka.Agents.Builder.Tools

  use Jido.Action,
    id: "jidoka/agents/builder/grep",
    name: "grep",
    description:
      "Find lines that contain the exact text. Returns the path, line number and line.",
    schema:
      Joi.object(
        %{
          path: Joi.string() |> Joi.optional(),
          query: Joi.string() |> Joi.min(1) |> Joi.max(256),
          limit: Joi.integer() |> Joi.min(1) |> Joi.max(100) |> Joi.optional()
        },
        unrecognized_keys: :error
      )

  @impl true
  def run(params, context), do: Tools.run(Coding.Grep, params, context)
end
