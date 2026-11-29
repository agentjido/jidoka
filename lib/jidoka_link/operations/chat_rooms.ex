defmodule JidokaLink.Operations.ChatRooms do
  @moduledoc false

  alias Jido.Joi
  alias JidokaLink.Operation

  @identifier Joi.string() |> Joi.min(1) |> Joi.max(255)
  @room_id Joi.required(@identifier)
  @agent_id Joi.string() |> Joi.min(1) |> Joi.max(64) |> Joi.required()
  @limit Joi.integer() |> Joi.min(1) |> Joi.max(50) |> Joi.optional()
  @cursor Joi.string() |> Joi.min(1) |> Joi.max(2_048) |> Joi.optional()

  @published [
    Operation.published(__ENV__, :create_room,
      id: "chat.rooms.create",
      kind: "command",
      version: 1,
      description: "Create a named group room owned by the caller.",
      target: :principal,
      facade: {:create_room, ["title"]},
      schema:
        Joi.object(%{"title" => Joi.string() |> Joi.min(1) |> Joi.max(200) |> Joi.required()},
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :open_dm,
      id: "chat.rooms.open_dm",
      kind: "command",
      version: 1,
      description: "Open the caller's standard direct conversation with a saved Agent.",
      target: "agent_id",
      facade: {:open_dm, ["agent_id"]},
      schema:
        Joi.object(%{"agent_id" => @agent_id},
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :add_agent,
      id: "chat.rooms.add_agent",
      kind: "command",
      version: 1,
      description: "Add a saved Agent to a group room.",
      target: "room_id",
      facade: {:add_agent, ["room_id", "agent_id"]},
      schema:
        Joi.object(%{"room_id" => @room_id, "agent_id" => @agent_id}, unrecognized_keys: :error)
    ),
    Operation.published(__ENV__, :list_rooms,
      id: "chat.rooms.list",
      kind: "query",
      version: 1,
      description: "List rooms visible to the caller.",
      target: :principal,
      facade: {:list, ["options"]},
      schema:
        Joi.object(
          %{
            "limit" => @limit,
            "after" => Joi.optional(@identifier),
            "agent_id" => Joi.optional(@agent_id),
            "options" =>
              Joi.object(
                %{
                  "limit" => @limit,
                  "after" => Joi.optional(@identifier),
                  "agent_id" => Joi.optional(@agent_id)
                },
                unrecognized_keys: :error
              )
              |> Joi.optional()
          },
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :get_room,
      id: "chat.rooms.get",
      kind: "query",
      version: 1,
      description: "Read a Chat room and its active participants.",
      target: "room_id",
      facade: {:get, ["room_id"]},
      schema: Joi.object(%{"room_id" => @room_id}, unrecognized_keys: :error)
    ),
    Operation.published(__ENV__, :history,
      id: "chat.history",
      kind: "query",
      version: 1,
      description: "Read a page of saved Chat messages, including thread replies.",
      target: "room_id",
      facade: {:history, ["room_id", "options"]},
      schema:
        Joi.object(
          %{
            "room_id" => @room_id,
            "limit" => @limit,
            "before" => @cursor,
            "after" => @cursor,
            "options" =>
              Joi.object(
                %{
                  "timeline" => Joi.optional(Joi.boolean()),
                  "thread_id" => Joi.optional(@identifier),
                  "limit" => @limit,
                  "before" => @cursor,
                  "after" => @cursor
                },
                unrecognized_keys: :error
              )
              |> Joi.optional()
          },
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :thread_reply_status,
      id: "chat.thread.reply_status",
      kind: "query",
      version: 1,
      description: "Read pending and failed Agent replies in a Chat thread.",
      target: "room_id",
      facade: {:thread_reply_status, ["room_id", "thread_id"]},
      schema:
        Joi.object(%{"room_id" => @room_id, "thread_id" => Joi.required(@identifier)},
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :get_message,
      id: "chat.message.get",
      kind: "query",
      version: 1,
      description: "Read the complete text and attachment descriptions of one message.",
      target: "room_id",
      facade: {:get_message, ["room_id", "message_id"]},
      schema:
        Joi.object(%{"room_id" => @room_id, "message_id" => Joi.required(@identifier)},
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :search_messages,
      id: "chat.search",
      kind: "query",
      version: 1,
      description: "Search saved messages in one accessible room.",
      target: "room_id",
      facade: {:search, ["room_id", "terms", "options"]},
      schema:
        Joi.object(
          %{
            "room_id" => @room_id,
            "terms" => Joi.string() |> Joi.min(1) |> Joi.max(160) |> Joi.required(),
            "options" =>
              Joi.object(
                %{
                  "limit" => Joi.integer() |> Joi.min(1) |> Joi.max(20) |> Joi.optional(),
                  "before" => @cursor
                },
                unrecognized_keys: :error
              )
              |> Joi.optional()
          },
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :respond_to_card,
      id: "chat.card.respond",
      kind: "command",
      version: 1,
      description: "Send a choice from a Chat card back to the Agent that sent it.",
      target: "room_id",
      facade: {:respond_to_card, ["room_id", "message_id", "option_id"]},
      schema:
        Joi.object(
          %{
            "room_id" => @room_id,
            "message_id" => Joi.required(@identifier),
            "option_id" => Joi.string() |> Joi.min(1) |> Joi.max(16) |> Joi.required()
          },
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :post,
      id: "chat.post",
      kind: "command",
      version: 1,
      description: "Post a message as the authenticated Chat participant.",
      target: "room_id",
      facade: {:post, ["room_id", "text", "retry_key", "options"]},
      schema:
        Joi.object(
          %{
            "room_id" => @room_id,
            "text" => Joi.string() |> Joi.min(1) |> Joi.max(16_000) |> Joi.required(),
            "retry_key" => Joi.required(@identifier),
            "reply_to_id" => Joi.optional(@identifier),
            "mention_agent_ids" =>
              Joi.list(Joi.string() |> Joi.min(1) |> Joi.max(64)) |> Joi.max(50) |> Joi.optional(),
            "options" =>
              Joi.object(
                %{
                  "thread_id" => Joi.optional(@identifier),
                  "mention_agent_ids" =>
                    Joi.list(Joi.string() |> Joi.min(1) |> Joi.max(64))
                    |> Joi.max(50)
                    |> Joi.optional()
                },
                unrecognized_keys: :error
              )
              |> Joi.optional()
          },
          unrecognized_keys: :error
        )
    )
  ]

  @doc "Returns the registered room operations."
  def operations do
    [published: @published, local: [operator_reply_status: 2, private_reply_status: 2]]
  end

  @doc "Dispatches an in-process room operation."
  def local({:operator_reply_status, caller, room_id}) do
    with {:ok, statuses} <- Jidoka.chat_operator_reply_status(caller, room_id) do
      {:ok, %{"replies" => Enum.map(statuses, &reply_status_view/1)}}
    end
  end

  def local({:private_reply_status, caller, room_id}) do
    with {:ok, statuses} <- Jidoka.chat_private_reply_status(caller, room_id),
         do: {:ok, %{"replies" => Enum.map(statuses, &reply_status_view/1)}}
  end

  @doc "Dispatches a published room operation."
  def run(:create_room, %{"title" => title}, %{principal: caller}) do
    case Jidoka.create_chat_group(caller, [], %{title: title}) do
      {:ok, room} -> {:ok, room_summary(room)}
      error -> public_error(error)
    end
  end

  def run(:open_dm, %{"agent_id" => id}, %{principal: caller}) do
    with {:ok, room} <- Jidoka.open_agent_chat(caller, id) do
      {:ok, room_summary(room)}
    else
      error -> public_error(error)
    end
  end

  def run(:add_agent, %{"room_id" => room_id, "agent_id" => id}, %{principal: caller}) do
    with {:ok, _revision} <- Jidoka.get_agent_definition(id),
         {:ok, room} <- Jidoka.add_chat_member(caller, room_id, {:agent, id}) do
      {:ok, Map.put(room_summary(room), "participants", participants(room))}
    else
      error -> public_error(error)
    end
  end

  def run(:list_rooms, input, %{principal: caller}) do
    opts =
      page_options(Map.merge(input, Map.get(input, "options", %{})), [:limit, :after, :agent_id])

    case Jidoka.list_chat_rooms(caller, opts) do
      {:ok, %{rooms: rooms, next: next}} ->
        {:ok, %{"rooms" => Enum.map(rooms, &room_summary/1), "next" => next}}

      error ->
        public_error(error)
    end
  end

  def run(:get_room, %{"room_id" => room_id}, %{principal: caller}) do
    case Jidoka.get_chat_room(caller, room_id) do
      {:ok, room} ->
        {:ok, Map.put(room_summary(room), "participants", participants(room))}

      error ->
        public_error(error)
    end
  end

  def run(:history, %{"room_id" => room_id} = input, %{principal: caller}) do
    input = Map.merge(input, Map.get(input, "options", %{}))
    opts = page_options(input, [:limit, :before, :after])

    case Jidoka.read_chat_history(caller, room_id, history_query(input, opts)) do
      {:ok, page} ->
        result = %{
          "messages" => Enum.map(page.messages, &message_view/1),
          "next" => page.next,
          "direction" => Atom.to_string(page.direction),
          "resume" => Map.get(page, :resume)
        }

        result =
          if Map.has_key?(page, :root),
            do: Map.put(result, "root", message_view(page.root)),
            else: result

        {:ok, result}

      error ->
        public_error(error)
    end
  end

  def run(:thread_reply_status, %{"room_id" => room_id, "thread_id" => root_id}, %{
        principal: caller
      }) do
    case Jidoka.chat_thread_reply_status(caller, room_id, root_id) do
      {:ok, statuses} ->
        {:ok, %{"replies" => Enum.map(statuses, &reply_status_view/1)}}

      error ->
        public_error(error)
    end
  end

  def run(:get_message, %{"room_id" => room_id, "message_id" => id}, %{principal: caller}) do
    case Jidoka.read_chat_history(caller, room_id, {:message_view, id}) do
      {:ok, message} -> {:ok, message_view(message)}
      error -> public_error(error)
    end
  end

  def run(:search_messages, %{"room_id" => room_id, "terms" => terms} = input, %{
        principal: caller
      }) do
    opts = page_options(Map.get(input, "options", %{}), [:limit, :before])

    case Jidoka.read_chat_history(caller, room_id, {:search, terms, opts}) do
      {:ok, page} ->
        {:ok, %{"messages" => Enum.map(page.messages, &message_view/1), "next" => page.next}}

      error ->
        public_error(error)
    end
  end

  def run(:post, %{"room_id" => room_id, "text" => text, "retry_key" => key} = input, context) do
    options = Map.get(input, "options", %{})
    mentions = Map.get(options, "mention_agent_ids", Map.get(input, "mention_agent_ids", []))

    attrs = %{
      text: text,
      thread_id: options["thread_id"],
      reply_to_id: input["reply_to_id"],
      mentions: Enum.map(mentions, &{:agent, &1})
    }

    opts = [idempotency_key: key, approved_link_receipt: context[:approved_chat_receipt]]

    case Jidoka.post_chat_message(context.principal, room_id, attrs, opts) do
      {:ok, message} -> {:ok, %{"room_id" => room_id, "message_id" => message.id}}
      error -> public_error(error)
    end
  end

  def run(:respond_to_card, input, %{principal: caller}) do
    %{"room_id" => room, "message_id" => source, "option_id" => option} = input

    case Jidoka.respond_to_chat_card(caller, room, source, option) do
      {:ok, message} -> {:ok, %{"room_id" => room, "message_id" => message.id}}
      error -> public_error(error)
    end
  end

  defp history_query(%{"thread_id" => id}, opts), do: {:thread, id, opts}
  defp history_query(%{"timeline" => true}, opts), do: {:timeline, opts}
  defp history_query(_input, opts), do: {:room, opts}

  defp reply_status_view(status) do
    %{
      "turn_id" => status.id,
      "agent_id" => status.agent_id,
      "message_id" => status.message_id,
      "status" => Atom.to_string(status.status),
      "owned" => status.owned?
    }
  end

  defp page_options(input, keys) do
    for key <- keys, {:ok, value} <- [Map.fetch(input, Atom.to_string(key))], do: {key, value}
  end

  defp room_summary(room) do
    %{
      "room_id" => room.id,
      "title" => room.title,
      "kind" => Atom.to_string(room.kind),
      "status" => Atom.to_string(room.status),
      "inserted_at" => room[:inserted_at] && DateTime.to_iso8601(room.inserted_at),
      "preview" => Map.get(room, :preview),
      "owner" => room_owner(room),
      "direct_agent_id" => Map.get(room, :direct_agent_id),
      "prompt_agent_id" => Map.get(room, :prompt_agent_id),
      "private_chat" => private_chat(Map.get(room, :private_chat)),
      "agent_ids" => Enum.map(room.agents, & &1.agent_id)
    }
  end

  defp private_chat(%{agent_id: agent, kind: kind}),
    do: %{"agent_id" => agent, "kind" => Atom.to_string(kind)}

  defp private_chat(nil), do: nil

  defp room_owner(%{owner: {kind, id}}), do: identity(kind, id)
  defp room_owner(%{owner_user_id: id}), do: identity(:human, id)

  defp participants(%{participants: members}) do
    Enum.map(members, fn %{principal: {kind, id}} -> identity(kind, id) end)
  end

  defp participants(%{owner_user_id: owner_id, agents: agents}) do
    [identity(:human, owner_id) | Enum.map(agents, &identity(:agent, &1.agent_id))]
  end

  defp message_view(message) do
    view = %{
      "message_id" => message.id,
      "sequence" => message.sequence,
      "author" => identity(message.author.kind, message.author.id),
      "text" => message.text,
      "thread_id" => message.thread_id,
      "reply_to_id" => message.reply_to_id,
      "reply_count" => Map.get(message, :reply_count, 0),
      "timestamp" => message.timestamp,
      "attachments" =>
        Enum.map(message.attachments, fn file ->
          Map.new(file, fn {key, value} -> {Atom.to_string(key), value} end)
        end),
      "truncated" => message.truncated?
    }

    case message do
      %{interaction: card} -> Map.put(view, "interaction", card)
      _message -> view
    end
  end

  defp identity(kind, id), do: %{"kind" => Atom.to_string(kind), "id" => id}

  defp public_error({:error, code})
       when code in [
              :agent_not_found,
              :room_not_found,
              :message_conflict,
              :interaction_already_answered,
              :invalid_history_cursor,
              :invalid_reply
            ],
       do: {:error, %{"code" => Atom.to_string(code)}}

  defp public_error({:error, :invalid_chat_principal}), do: {:error, :forbidden}

  defp public_error({:error, code})
       when code in [
              :invalid_room,
              :invalid_room_query,
              :invalid_chat_post,
              :invalid_chat_search,
              :invalid_chat_interaction
            ],
       do: {:error, :invalid_input}

  defp public_error({:error, _reason}), do: {:error, %{"code" => "operation_failed"}}
end
