defmodule Jidoka.Agents.Operator.Remember do
  @moduledoc false

  alias Jido.Joi
  alias Jidoka.Agents.Operator.Memory

  use Jido.Action,
    id: "jidoka/agents/operator/remember",
    name: "remember_note",
    description: "Save a note by key in this private chat when the user asks.",
    schema:
      Joi.object(%{
        key: Joi.string() |> Joi.min(1) |> Joi.max(80),
        text: Joi.string() |> Joi.min(1) |> Joi.max(2_000)
      })

  @impl Jido.Action
  def run(%{key: key, text: text}, %{agent_id: "operator", jidoka_operator_dm_id: room}) do
    {:ok, %{saved: true, key: key}, [Memory.remember(room, key, text)]}
  end

  def run(_params, _context), do: {:error, :operator_chat_required}
end
