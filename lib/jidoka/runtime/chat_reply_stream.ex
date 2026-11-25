defmodule Jidoka.Runtime.ChatReplyStream do
  @moduledoc false
  @behaviour Jido.Signal.Dispatch.Adapter

  alias Jido.{Joi, Signal}
  alias Jidoka.Chat

  def dispatch(owner, work),
    do: {__MODULE__, [owner: owner, room: work.room_id, turn: work.id, trigger: work.trigger_id]}

  @impl true
  def options_schema do
    id = Joi.string() |> Joi.required()
    Joi.keyword([owner: id, room: id, turn: id, trigger: Joi.string()], unrecognized_keys: :error)
  end

  @impl true
  def deliver(%Signal{type: "jido.ai.model.stream.started", data: %{stream_id: id}}, opts),
    do: publish(opts, {:start, id})

  def deliver(
        %Signal{
          type: "jido.ai.model.stream.chunk",
          data: %{stream_id: id, chunk: %{type: :content, text: text}}
        },
        opts
      )
      when is_binary(text) and text != "",
      do: publish(opts, {:text, id, text})

  def deliver(%Signal{type: "jido.ai.model.stream.failed", data: %{stream_id: id}}, opts),
    do: publish(opts, {:discard, id})

  def deliver(
        %Signal{
          type: "jido.ai.model.stream.completed",
          data: %{stream_id: id, outcome: :tool_calls}
        },
        opts
      ),
      do: publish(opts, {:discard, id})

  def deliver(%Signal{type: "jidoka.operator.lua.progress", data: call}, opts) do
    case opts[:trigger] do
      message_id when is_binary(message_id) -> publish(opts, {:lua_call, message_id, call})
      nil -> :ok
    end
  end

  def deliver(_signal, _opts), do: :ok

  defp publish(opts, event) do
    Chat.publish_reply_progress(opts[:owner], opts[:room], opts[:turn], event)
  end
end
