defmodule Jidoka.Chat.Posts do
  @moduledoc false

  alias Jido.Chat.{Content, Message}
  alias Jido.Chat.Runtime.Bus

  alias Jidoka.Chat.{
    Attachments,
    Domain,
    History,
    Interaction,
    NativeRuntime,
    NativeStorage,
    Replies,
    Rooms,
    Storage,
    TurnEvents
  }

  @post_fields [:text, :thread_id, :reply_to_id, :mentions, :attachments]
  @max_text_bytes 16_000

  @doc "Saves a message to a room."
  def post(caller, room_id, text, opts) when is_binary(text),
    do: post(caller, room_id, %{text: text}, opts)

  def post(caller, room_id, attrs, opts) when is_binary(room_id) and is_map(attrs) do
    files = Map.get(attrs, :attachments, [])

    with true <- Keyword.keyword?(opts),
         {receipt, message_opts} <- Keyword.pop(opts, :approved_link_receipt),
         {:ok, key} <- Rooms.principal(caller),
         {:ok, id} <- message_id(room_id, key, message_opts),
         {:ok, message} <- message(room_id, key, id, attrs) do
      commit(message, key, :post, files, receipt)
    else
      false -> {:error, :invalid_chat_post}
      {:error, _reason} = error -> error
    end
  end

  def post(_caller, _room_id, _attrs, _opts), do: {:error, :invalid_chat_post}

  @doc "Saves a user prompt and queues a reply."
  def prompt(caller, room_id, agent_id, text, retry_key)
      when is_binary(room_id) and is_binary(retry_key) do
    with {:ok, key} <- Rooms.principal(caller),
         {:ok, id} <- message_id({room_id, :prompt}, key, idempotency_key: retry_key),
         {:ok, message} <- message(room_id, key, id, %{text: text}) do
      commit(message, key, {:prompt, agent_id}, [])
    end
  end

  def prompt(_caller, _room_id, _agent_id, _text, _retry_key), do: {:error, :invalid_chat_post}

  @doc "Queues a scheduled prompt under the scheduler's identity."
  def scheduled_prompt(owner, room_id, agent_id, text, occurrence) do
    with {:ok, "human:" <> _id = key} <- Rooms.principal(owner),
         {:ok, id} <- message_id({room_id, :schedule}, key, idempotency_key: occurrence),
         {:ok, message} <- message(room_id, key, id, %{text: text}) do
      message = %{message | actor: %{message.actor | id: "scheduler", kind: :system}}
      commit(message, key, {:prompt, agent_id}, [])
    end
  end

  @doc "Saves a response to an interaction card."
  def respond(caller, room_id, source_id, option) do
    with {:ok, "human:" <> _id = key} <- Rooms.principal(caller),
         {:ok, _room} <- Rooms.access(room_id, key),
         {:ok, %Message{actor: %{id: agent}} = source} <-
           History.read(room_id, key, {:message, source_id}),
         %{metadata: %{"recipient" => ^key}} = card <- Interaction.card(source),
         %{label: label} <- Enum.find(card.components, &(&1.kind == :button and &1.id == option)),
         id = Interaction.response_id(room_id, key, source_id),
         text = "I selected “#{label}” on the “#{card.title}” card.",
         {:ok, message} <- message(room_id, key, id, %{text: text, reply_to_id: source_id}) do
      committed = %{message | metadata: Map.put(message.metadata, "card_choice", label)}
      commit(committed, key, {:card, agent}, [])
    else
      {:error, reason} when reason in [:room_not_found, :chat_storage_error] -> {:error, reason}
      _invalid -> {:error, :invalid_chat_interaction}
    end
  end

  defp commit(%Message{room_id: room_id} = message, key, delivery, files, receipt \\ nil) do
    with {:ok, {result, notification, reply_work_added?}} <-
           Rooms.transact(room_id, fn ->
             commit_locked(message, key, delivery, files, receipt)
           end) do
      if notification do
        {message_id, recipients} = notification
        notify(room_id, recipients)
        notify_native(room_id, message_id)
      end

      if reply_work_added?, do: Replies.notify_available()
      if match?(%{turn_id: _}, receipt), do: TurnEvents.notify(receipt.turn_id, :link_write)

      {:ok, result}
    end
  end

  defp commit_locked(message, key, delivery, files, receipt) do
    with {:ok, room} <- lock_room(message.room_id, key, delivery),
         {:ok, existing} <- Storage.get_message(Domain, message.id),
         {:ok, members} <- Rooms.active_members(room.id),
         {:ok, committed} <- append(message, existing, delivery),
         {:ok, result, reply_work_added?} <-
           enqueue(committed, members, existing, delivery, receipt),
         :ok <- record_approved_write(receipt, committed.id, existing),
         :ok <- store_attachments(existing, files) do
      notification = notification(existing, delivery, committed, room, members)

      {:ok, {result, notification, reply_work_added?}}
    end
  end

  defp record_approved_write(%{turn_id: turn} = receipt, message_id, existing) do
    details =
      Map.merge(receipt, %{
        message_id: message_id,
        status: if(existing, do: :replayed, else: :committed)
      })

    TurnEvents.record(turn, :link_write, System.system_time(:millisecond), details)
  end

  defp record_approved_write(_receipt, _message_id, _existing), do: :ok

  defp store_attachments(nil, files), do: Attachments.store(files)
  defp store_attachments(%Message{}, _files), do: :ok

  defp lock_room(id, key, :post), do: Rooms.lock_for_post(id, key)
  defp lock_room(id, key, {:prompt, agent_id}), do: Rooms.lock_for_prompt(id, key, agent_id)

  defp lock_room(id, key, {:card, agent}) do
    with {:ok, room} <- Rooms.lock_for_post(id, key),
         {:ok, _room} <- Rooms.lock_for_post(id, "agent:" <> agent),
         do: {:ok, room}
  end

  defp append(message, %Message{} = existing, {:card, _agent}) do
    if existing.metadata["card_choice"] == message.metadata["card_choice"],
      do: {:ok, existing},
      else: {:error, :interaction_already_answered}
  end

  defp append(message, _existing, _delivery), do: Storage.append_message(Domain, message)

  @doc "Gets the notification topic for a room."
  def topic(room_id, principal_key), do: "chat:" <> room_id <> ":" <> principal_key

  @doc "Publishes a notification about a room change."
  def notify_room(room_id) do
    with {:ok, members} <- Rooms.active_members(room_id) do
      notify(room_id, Enum.map(members, & &1.principal_key))
    end
  end

  @doc "Notifies the native room runtime of committed changes."
  def notify_native(room_id, message_id) do
    with {:ok, _bus} <- NativeRuntime.runtime_bus(),
         {:ok, %{signal: signal}} <- NativeStorage.get_history(Domain, room_id, message_id) do
      Bus.notify(NativeRuntime, signal)
    else
      _unavailable -> :ok
    end
  end

  defp enqueue(message, _members, %Message{}, :post, _receipt), do: {:ok, message, false}

  defp enqueue(message, members, nil, :post, receipt) do
    with {:ok, added?} <- Replies.enqueue(message, members, receipt), do: {:ok, message, added?}
  end

  defp enqueue(message, _members, existing, {:prompt, agent_id}, nil) do
    with {:ok, id} <- Replies.enqueue_prompt(message, agent_id, existing),
         do: {:ok, id, is_nil(existing)}
  end

  defp enqueue(message, _members, existing, {:card, agent}, nil) do
    with {:ok, _turn} <- Replies.enqueue_prompt(message, agent, existing),
         do: {:ok, message, is_nil(existing)}
  end

  defp message(room_id, key, id, attrs) do
    {kind, author} = Rooms.identity(key)
    text = Map.get(attrs, :text, "")
    thread = Map.get(attrs, :thread_id)
    parent = Map.get(attrs, :reply_to_id)

    with true <- Map.keys(attrs) -- @post_fields == [],
         true <- valid_link?(thread) and valid_link?(parent),
         {:ok, attachments} <- Attachments.prepare(Map.get(attrs, :attachments, [])),
         true <- valid_text?(text, attachments),
         {:ok, mentions} <- mentions(Map.get(attrs, :mentions, [])) do
      {:ok,
       Message.new(%{
         id: id,
         room_id: room_id,
         actor: %{id: author, kind: kind},
         role: if(kind == :human, do: :user, else: :assistant),
         content:
           if(String.trim(text) == "", do: attachments, else: [Content.text(text) | attachments]),
         thread_id: thread,
         reply_to_id: parent,
         metadata: %{"mentions" => mentions}
       })}
    else
      _invalid -> {:error, :invalid_chat_post}
    end
  end

  defp valid_text?(text, attachments),
    do:
      is_binary(text) and byte_size(text) <= @max_text_bytes and String.valid?(text) and
        not String.contains?(text, <<0>>) and (attachments != [] or String.trim(text) != "")

  defp valid_link?(nil), do: true
  defp valid_link?(id), do: is_binary(id) and byte_size(id) in 1..255 and String.valid?(id)

  defp mentions(values) when is_list(values) and length(values) <= 50 do
    values
    |> Enum.reduce_while({:ok, []}, fn value, {:ok, keys} ->
      case Rooms.principal(value) do
        {:ok, key} -> {:cont, {:ok, [key | keys]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, keys} ->
        mentions =
          keys
          |> Enum.uniq()
          |> Enum.sort()
          |> Enum.map(fn key ->
            {kind, id} = Rooms.identity(key)
            %{"kind" => Atom.to_string(kind), "id" => id}
          end)

        {:ok, mentions}

      error ->
        error
    end
  end

  defp mentions(_values), do: {:error, :invalid_chat_mentions}

  defp message_id(scope, key, opts) do
    if Keyword.keyword?(opts) and Keyword.keys(opts) -- [:idempotency_key] == [] do
      case Keyword.get(opts, :idempotency_key) do
        nil ->
          {:ok, "msg_" <> Jido.Id.uuid7()}

        retry when is_binary(retry) and byte_size(retry) in 1..255 ->
          digest = :crypto.hash(:sha256, :erlang.term_to_binary({1, scope, key, retry}))
          {:ok, "msg_" <> Base.url_encode64(digest, padding: false)}

        _invalid ->
          {:error, :invalid_chat_post}
      end
    else
      {:error, :invalid_chat_post}
    end
  end

  defp recipients(room, []), do: ["human:" <> room.owner_user_id]
  defp recipients(_room, members), do: Enum.map(members, & &1.principal_key)

  defp notify(room_id, recipients) do
    Enum.each(recipients, fn key ->
      case Rooms.access(room_id, key) do
        {:ok, _room} ->
          Phoenix.PubSub.broadcast(Jidoka.PubSub, topic(room_id, key), {:chat_changed, room_id})

        {:error, _reason} ->
          :ok
      end
    end)
  end

  defp notification(existing, delivery, committed, room, members) do
    if is_nil(existing) or delivery == :post,
      do: {committed.id, recipients(room, members)}
  end
end
