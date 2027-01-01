defmodule Jidoka.Agents.Builder.Tools.RunCheck do
  @moduledoc false

  alias Jido.Joi
  alias Jido.Realm.Coding
  alias Jidoka.Agents.Builder.Tools

  use Jido.Action,
    id: "jidoka/agents/builder/run_check",
    name: "run_check",
    description:
      "Run one of the checks that the host named, such as the tests, against the workspace files.",
    schema:
      Joi.object(
        %{
          name: Joi.string()
        },
        unrecognized_keys: :error
      )

  @impl true
  def run(params, context), do: Tools.run(Coding.RunCheck, params, context)
end
