defmodule Jidoka.Agents.Operator.Recall do
  @moduledoc false

  alias Jido.Joi
  alias Jidoka.Agents.Operator.Memory

  use Jido.Action,
    id: "jidoka/agents/operator/recall",
    name: "recall_note",
    description: "Find a saved note by key in this private chat.",
    schema: Joi.object(%{key: Joi.string() |> Joi.min(1) |> Joi.max(80)})

  @impl Jido.Action
  def run(%{key: key}, %{
        agent_id: "operator",
        jidoka_operator_dm_id: room,
        agent_state: %{memory: %{notes: notes}}
      }) do
    {:ok, Memory.recall(notes, room, key)}
  end

  def run(_params, _context), do: {:error, :operator_chat_required}
end
