defmodule Jidoka.Agents.Builder.Tools.Read do
  @moduledoc "Read one file, or up to six paths. Keep the revision: edit needs it."

  alias Jido.Joi
  alias Jido.Realm.Coding
  alias Jidoka.Agents.Builder.Tools

  use Jido.Action,
    id: "jidoka/agents/builder/read",
    name: "read",
    description: "Read one file, or up to six paths. Keep the revision: edit needs it.",
    schema:
      Joi.object(
        %{
          path: Joi.string() |> Joi.optional(),
          paths: Joi.list(Joi.string()) |> Joi.max(6) |> Joi.optional(),
          start_line: Joi.integer() |> Joi.min(1) |> Joi.max(100_000) |> Joi.optional(),
          line_count: Joi.integer() |> Joi.min(1) |> Joi.max(200) |> Joi.optional()
        },
        unrecognized_keys: :error
      )

  @impl true
  def run(params, context), do: Tools.run(Coding.Read, params, context)
end
