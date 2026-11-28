defmodule JidokaLink.Operations.Chat do
  @moduledoc false

  alias Jido.Joi
  alias JidokaLink.Operation

  @agent_id Joi.string() |> Joi.min(1) |> Joi.max(64) |> Joi.required()
  @id Joi.string() |> Joi.min(1) |> Joi.max(255) |> Joi.required()
  @text Joi.string() |> Joi.min(1) |> Joi.max(16_000) |> Joi.required()
  @turn_fields ["agent_id", "room_id", "turn_id"]
  @turn_schema Joi.object(%{"agent_id" => @agent_id, "room_id" => @id, "turn_id" => @id},
                 unrecognized_keys: :error
               )

  @published [
    Operation.published(__ENV__, :start,
      id: "chat.start",
      kind: "command",
      version: 1,
      description: "Start a fresh private conversation with one Agent.",
      target: "agent_id",
      facade: {:start, ["agent_id"]},
      schema:
        Joi.object(
          %{
            "agent_id" => @agent_id,
            "retry_key" => Joi.string() |> Joi.min(1) |> Joi.max(255) |> Joi.optional()
          },
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :prompt,
      id: "chat.prompt",
      kind: "command",
      version: 1,
      description:
        "Save a text prompt and queue one Agent turn. Reuse the retry key for the same prompt.",
      target: "agent_id",
      facade: {:prompt, ["agent_id", "room_id", "text", "retry_key"]},
      schema:
        Joi.object(
          %{"agent_id" => @agent_id, "room_id" => @id, "text" => @text, "retry_key" => @id},
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :turn,
      id: "chat.turn",
      kind: "query",
      version: 1,
      description: "Read the durable outcome of an Agent turn requested by the caller.",
      target: "agent_id",
      facade: {:turn, @turn_fields},
      schema: @turn_schema
    ),
    Operation.published(__ENV__, :cancel,
      id: "chat.cancel",
      kind: "command",
      version: 1,
      description: "Cancel a queued or active Agent turn requested by the caller.",
      target: "agent_id",
      facade: {:cancel, @turn_fields},
      schema: @turn_schema
    )
  ]

  @doc "Returns the registered Session chat operations."
  def operations do
    [
      published: @published,
      local: [
        open_agent_dm: 2,
        create_group: 2,
        add_agent: 3,
        post: 4,
        get: 2,
        list: 2,
        history: 3,
        attachment_limits: 0,
        subscribe: 2,
        unsubscribe: 2,
        subscribe_reply_progress: 2,
        unsubscribe_reply_progress: 2,
        operator_lua_calls: 3
      ]
    ]
  end

  @doc "Dispatches a published Session chat operation."
  def run(:start, %{"agent_id" => agent_id} = input, %{principal: caller}) do
    with {:ok, room} <- Jidoka.start_chat_conversation(caller, agent_id, input["retry_key"]) do
      {:ok, %{"room_id" => room.id}}
    else
      error -> public_error(error)
    end
  end

  def run(:prompt, input, %{principal: caller}) do
    with {:ok, id} <-
           Jidoka.prompt_chat(
             caller,
             input["room_id"],
             input["agent_id"],
             input["text"],
             input["retry_key"]
           ),
         {:ok, turn} <- Jidoka.get_chat_turn(caller, input["room_id"], input["agent_id"], id) do
      {:ok, %{"turn_id" => id, "message_id" => turn.message_id}}
    else
      error -> public_error(error)
    end
  end

  def run(:turn, input, %{principal: caller}) do
    with {:ok, turn} <-
           Jidoka.get_chat_turn(caller, input["room_id"], input["agent_id"], input["turn_id"]) do
      {:ok, turn_result(turn)}
    else
      error -> public_error(error)
    end
  end

  def run(:cancel, input, %{principal: caller}) do
    with {:ok, turn} <-
           Jidoka.cancel_chat_turn(caller, input["room_id"], input["agent_id"], input["turn_id"]) do
      {:ok, turn_result(turn)}
    else
      error -> public_error(error)
    end
  end

  defp turn_result(%{id: id, status: :pending}), do: %{"turn_id" => id, "status" => "pending"}

  defp turn_result(%{id: id, status: :cancelled}), do: %{"turn_id" => id, "status" => "cancelled"}

  defp turn_result(%{id: id, status: :completed, reply: reply}),
    do: %{
      "turn_id" => id,
      "status" => "completed",
      "reply" => %{"message_id" => reply.id, "text" => reply.text}
    }

  defp turn_result(%{id: id, status: :failed, error: code}),
    do: %{"turn_id" => id, "status" => "failed", "error" => %{"code" => code}}

  defp public_error({:error, code})
       when code in [
              :agent_not_found,
              :room_not_found,
              :turn_not_found,
              :message_conflict,
              :turn_not_cancelable,
              :cancellation_pending
            ],
       do: {:error, %{"code" => Atom.to_string(code)}}

  defp public_error({:error, :invalid_chat_principal}), do: {:error, :forbidden}

  defp public_error({:error, code}) when code in [:invalid_room, :invalid_chat_post],
    do: {:error, :invalid_input}

  defp public_error({:error, _reason}), do: {:error, %{"code" => "operation_failed"}}

  @doc "Dispatches an in-process Session chat operation."
  def local({:open_agent_dm, caller, id}) do
    with {:ok, _revision} <- Jidoka.get_agent_definition(id) do
      Jidoka.open_chat_dm(caller, [caller, {:agent, id}])
    end
  end

  def local({:create_group, caller, title}),
    do: Jidoka.create_chat_group(caller, [], %{title: title})

  def local({:add_agent, caller, room_id, agent_id}),
    do: Jidoka.add_chat_member(caller, room_id, {:agent, agent_id})

  def local({:post, caller, room_id, attrs, retry_key}),
    do: Jidoka.post_chat_message(caller, room_id, attrs, idempotency_key: retry_key)

  def local({:get, caller, room_id}), do: Jidoka.get_chat_room(caller, room_id)
  def local({:list, caller, opts}), do: Jidoka.list_chat_rooms(caller, opts)

  def local({:history, caller, room_id, query}),
    do: Jidoka.read_chat_history(caller, room_id, query)

  def local(:attachment_limits), do: Jidoka.chat_attachment_limits()

  def local({:subscribe, caller, room_id}), do: Jidoka.subscribe_chat(caller, room_id)
  def local({:unsubscribe, caller, room_id}), do: Jidoka.unsubscribe_chat(caller, room_id)

  def local({:subscribe_reply_progress, caller, room_id}),
    do: Jidoka.subscribe_chat_reply_progress(caller, room_id)

  def local({:unsubscribe_reply_progress, caller, room_id}),
    do: Jidoka.unsubscribe_chat_reply_progress(caller, room_id)

  def local({:operator_lua_calls, caller, room_id, message_id}),
    do: Jidoka.operator_lua_calls(caller, room_id, message_id)
end
