defmodule Jidoka.Agents.Builder.Tools.Edit do
  @moduledoc "Replace one exact piece of text in a file. Pass the revision from your latest read of it."

  alias Jido.Joi
  alias Jido.Realm.Coding
  alias Jidoka.Agents.Builder.Tools

  use Jido.Action,
    id: "jidoka/agents/builder/edit",
    name: "edit",
    description:
      "Replace one exact piece of text in a file. Pass the revision from your latest read of it.",
    schema:
      Joi.object(
        %{
          path: Joi.string(),
          revision: Joi.string(),
          old_text: Joi.string(),
          new_text: Joi.string()
        },
        unrecognized_keys: :error
      )

  @impl true
  def run(params, context), do: Tools.run(Coding.Edit, params, context)
end
