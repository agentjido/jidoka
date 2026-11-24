defmodule Jidoka.Agents.Actions.PostChatMessage do
  @moduledoc false

  use Jido.Action,
    name: "post_chat_message",
    description: "Post as the current Agent in a Chat room that it has joined.",
    schema:
      Jido.Joi.object(%{
        room_id: Jido.Joi.string() |> Jido.Joi.min(1) |> Jido.Joi.max(255),
        text: Jido.Joi.string() |> Jido.Joi.min(1) |> Jido.Joi.max(16_000),
        reply_to_id: Jido.Joi.string() |> Jido.Joi.max(255) |> Jido.Joi.optional(),
        mention_agent_ids:
          Jido.Joi.list(Jido.Joi.string() |> Jido.Joi.min(1) |> Jido.Joi.max(64))
          |> Jido.Joi.max(50)
          |> Jido.Joi.default([]),
        idempotency_key: Jido.Joi.string() |> Jido.Joi.max(255)
      })

  @impl true
  def run(params, %{agent_id: agent_id} = context) when is_binary(agent_id) and agent_id != "" do
    mentions =
      if context[:jidoka_chat_automatic_reply],
        do: [],
        else: Enum.map(params.mention_agent_ids, &{:agent, &1})

    attrs = params |> Map.take([:text, :reply_to_id]) |> Map.put(:mentions, mentions)

    with {:ok, message} <-
           Jidoka.Chat.post_message({:agent, agent_id}, params.room_id, attrs,
             idempotency_key: params.idempotency_key
           ) do
      {:ok, %{message_id: message.id, room_id: message.room_id}}
    end
  end

  def run(_params, _context), do: {:error, :chat_agent_identity_required}
end
