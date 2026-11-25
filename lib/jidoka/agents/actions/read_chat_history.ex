defmodule Jidoka.Agents.Actions.ReadChatHistory do
  @moduledoc false

  use Jido.Action,
    name: "read_chat_history",
    description:
      "Read a chat thread, relevant context, or your activity in a room you belong to.",
    schema:
      Jido.Joi.object(%{
        room_id: Jido.Joi.string() |> Jido.Joi.min(1) |> Jido.Joi.max(255),
        view:
          Jido.Joi.enum(
            [
              context: "context",
              thread: "thread",
              threads: "threads",
              timeline: "timeline",
              window: "window",
              authored: "authored",
              replies: "replies",
              mentions: "mentions",
              search: "search"
            ],
            coerce: true
          )
          |> Jido.Joi.default(:context),
        message_id: Jido.Joi.string() |> Jido.Joi.max(255) |> Jido.Joi.optional(),
        thread_id: Jido.Joi.string() |> Jido.Joi.max(255) |> Jido.Joi.optional(),
        terms: Jido.Joi.string() |> Jido.Joi.max(160) |> Jido.Joi.optional(),
        mine: Jido.Joi.boolean() |> Jido.Joi.default(false),
        before: Jido.Joi.string() |> Jido.Joi.max(2_048) |> Jido.Joi.optional(),
        after: Jido.Joi.string() |> Jido.Joi.max(2_048) |> Jido.Joi.optional(),
        limit: Jido.Joi.integer() |> Jido.Joi.min(1) |> Jido.Joi.max(20) |> Jido.Joi.default(10)
      })

  @impl true
  def run(params, %{agent_id: agent_id}) when is_binary(agent_id) and agent_id != "" do
    Jidoka.Chat.read_history({:agent, agent_id}, params.room_id, query(params))
  end

  def run(_params, _context), do: {:error, :chat_agent_identity_required}

  defp query(%{view: :context} = params), do: {:context, params[:message_id]}
  defp query(%{view: :thread} = params), do: {:thread, params[:message_id], page_options(params)}

  defp query(%{view: :threads} = params),
    do: {:threads, [mine: params.mine] ++ page_options(params)}

  defp query(%{view: :window} = params), do: {:window, params[:message_id], [limit: params.limit]}
  defp query(%{view: :timeline} = params), do: {:timeline, page_options(params)}

  defp query(%{view: :search} = params) do
    {:search, params[:terms],
     [thread_id: params[:thread_id], before: params[:before], limit: params.limit]}
  end

  defp query(%{view: kind} = params),
    do: {:activity, kind, [thread_id: params[:thread_id]] ++ page_options(params)}

  defp page_options(params),
    do: [limit: params.limit, before: params[:before], after: params[:after]]
end
