defmodule Jidoka.Agents.Builder.Tools.Bash do
  @moduledoc false

  alias Jido.Joi
  alias Jido.Realm.Coding
  alias Jidoka.Agents.Builder.Tools

  use Jido.Action,
    id: "jidoka/agents/builder/bash",
    name: "bash",
    description:
      "Run a Bash command in a container. The workspace files are read-only there. A person reviews each command.",
    schema:
      Joi.object(
        %{
          command: Joi.string(),
          cwd: Joi.string() |> Joi.optional(),
          timeout_ms: Joi.integer() |> Joi.min(1) |> Joi.max(30_000) |> Joi.optional()
        },
        unrecognized_keys: :error
      )

  @impl true
  def run(params, context), do: Tools.run(Coding.Bash, params, context)
end
