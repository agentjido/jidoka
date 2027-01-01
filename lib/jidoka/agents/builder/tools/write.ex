defmodule Jidoka.Agents.Builder.Tools.Write do
  @moduledoc "Create a new text file. It cannot replace an existing file; use edit for that."

  alias Jido.Joi
  alias Jido.Realm.Coding
  alias Jidoka.Agents.Builder.Tools

  use Jido.Action,
    id: "jidoka/agents/builder/write",
    name: "write",
    description: "Create a new text file. It cannot replace an existing file; use edit for that.",
    schema:
      Joi.object(
        %{
          path: Joi.string(),
          content: Joi.string()
        },
        unrecognized_keys: :error
      )

  @impl true
  def run(params, context), do: Tools.run(Coding.Write, params, context)
end
