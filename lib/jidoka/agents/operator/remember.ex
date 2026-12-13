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
  def run(%{key: key, text: text}, %{agent_id: "operator", jidoka_operator_dm_id: room})
      when is_binary(room) and room != "" do
    if valid_bytes?(key, 80) and valid_bytes?(text, 2_000) do
      {:ok, %{saved: true, key: key}, [Memory.remember(room, key, text)]}
    else
      {:error, :invalid_input}
    end
  end

  def run(_params, _context), do: {:error, :operator_chat_required}

  defp valid_bytes?(text, limit),
    do: is_binary(text) and byte_size(text) in 1..limit and String.valid?(text)
end
