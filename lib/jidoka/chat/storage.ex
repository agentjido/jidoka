defmodule Jidoka.Chat.Storage do
  @moduledoc "Reads and appends the stored Jidoka Chat transcript."

  require Ash.Query

  alias Jido.Agent.Address
  alias Jido.Chat.Message
  alias Jidoka.Chat.{History, MessageMention, Room, RoomMessage, Search}

  @resources [Room, RoomMessage, MessageMention]
  @domain Jidoka.Chat.Domain
  @transaction_error_key {__MODULE__, :transaction_error}

  @doc "Saves the room metadata."
  def put_room(_resource, room) when is_map(room) do
    with {:ok, attrs} <- room_attributes(room) do
      case Ash.get(Room, attrs.id, domain: @domain, authorize?: false, not_found_error?: false) do
        {:ok, nil} -> create_room(attrs)
        {:ok, record} -> compatible_room(record, attrs)
        {:error, _error} -> {:error, :chat_storage_error}
      end
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  def put_room(_resource, _room), do: {:error, :invalid_room}

  @doc "Reads the stored room metadata."
  def get_room(_resource, id) when is_binary(id) and id != "" do
    case Ash.get(Room, id, domain: @domain, authorize?: false, not_found_error?: false) do
      {:ok, nil} -> {:ok, nil}
      {:ok, room} -> {:ok, public_room(room)}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  def get_room(_resource, _id), do: {:error, :invalid_room_id}

  @doc "Replaces the stored membership of a room."
  def put_members(_resource, room_id, members)
      when is_binary(room_id) and room_id != "" and is_list(members) do
    with true <- length(members) == length(Enum.uniq(members)),
         {:ok, encoded} <- encode_members(members),
         {:ok, room} <- fetch_room(room_id) do
      store_members(room, members, encoded)
    else
      false -> {:error, :invalid_members}
      {:error, _reason} = error -> error
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  def put_members(_resource, _room_id, _members), do: {:error, :invalid_members}

  defp store_members(room, members, encoded) do
    if members(room) == members do
      {:ok, members}
    else
      with {:ok, updated} <- update_room(room, %{members: %{"items" => encoded}}) do
        {:ok, members(updated)}
      end
    end
  end

  @doc "Reads the stored membership of a room."
  def get_members(_resource, id) when is_binary(id) and id != "" do
    case Ash.get(Room, id, domain: @domain, authorize?: false, not_found_error?: false) do
      {:ok, nil} -> {:ok, []}
      {:ok, room} -> {:ok, members(room)}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  def get_members(_resource, _id), do: {:error, :invalid_room_id}

  @doc "Appends a message to its room."
  def append_message(_resource, %Jido.Chat.Message{} = message) do
    case :global.trans({{__MODULE__, :append_message, message.room_id}, self()}, fn ->
           append_selected_message(message)
         end) do
      :aborted -> {:error, :chat_storage_busy}
      result -> result
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  def append_message(_resource, _message), do: {:error, :invalid_message}

  @doc false
  @spec get_message(term(), String.t()) ::
          {:ok, Jido.Chat.Message.t() | nil} | {:error, term()}
  def get_message(_resource, id) when is_binary(id) and id != "" do
    case Ash.get(RoomMessage, id, domain: @domain, authorize?: false, not_found_error?: false) do
      {:ok, nil} -> {:ok, nil}
      {:ok, record} -> {:ok, Message.from_map(record.payload)}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  def get_message(_resource, _id), do: {:error, :invalid_message_id}

  @doc "Lists stored messages for a room."
  def list_messages(_resource, room_id, opts \\ [])

  def list_messages(_resource, room_id, opts)
      when is_binary(room_id) and room_id != "" and is_list(opts) do
    with {:ok, limit} <- message_limit(opts) do
      query =
        RoomMessage
        |> Ash.Query.filter(room_id == ^room_id)
        |> Ash.Query.sort(sequence: :asc, id: :asc)

      query = if limit, do: Ash.Query.limit(query, limit), else: query

      case Ash.read(query, domain: @domain, authorize?: false) do
        {:ok, records} -> {:ok, Enum.map(records, &Message.from_map(&1.payload))}
        {:error, _error} -> {:error, :chat_storage_error}
      end
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  def list_messages(_resource, _room_id, _opts), do: {:error, :invalid_options}

  @doc "Applies room storage commands in one transaction."
  def commit(resource, commands) when is_list(commands) do
    Process.delete(@transaction_error_key)

    result =
      Ash.transact(@resources, fn -> apply_commands(resource, commands) end, timeout: 15_000)

    original_error = Process.delete(@transaction_error_key)

    case result do
      {:ok, results} -> {:ok, results}
      {:error, _reason} when not is_nil(original_error) -> {:error, original_error}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  after
    Process.delete(@transaction_error_key)
  end

  def commit(_resource, _commands), do: {:error, :invalid_storage_command}

  defp apply_commands(resource, commands) do
    commands
    |> Enum.reduce_while({:ok, []}, fn command, {:ok, results} ->
      case apply_command(resource, command) do
        {:ok, result} -> {:cont, {:ok, [result | results]}}
        {:error, reason} -> rollback(reason)
      end
    end)
    |> case do
      {:ok, results} -> Enum.reverse(results)
      other -> other
    end
  end

  defp apply_command(resource, {:append_message, message}), do: append_message(resource, message)
  defp apply_command(resource, {:put_room, room}), do: put_room(resource, room)

  defp apply_command(resource, {:put_members, id, members}),
    do: put_members(resource, id, members)

  defp apply_command(_resource, _command), do: {:error, :invalid_storage_command}

  defp room_attributes(room) do
    attrs = %{
      id: Map.get(room, :id),
      owner_user_id: Map.get(room, :owner_user_id),
      title: Map.get(room, :title, "New room"),
      status: Map.get(room, :status, :open),
      metadata: Map.get(room, :metadata, %{})
    }

    if is_binary(attrs.id) and attrs.id != "" and is_binary(attrs.owner_user_id) and
         attrs.owner_user_id != "" and is_binary(attrs.title) and attrs.title != "" and
         attrs.status in [:open, :closed] and is_map(attrs.metadata) do
      {:ok, attrs}
    else
      {:error, :invalid_room}
    end
  end

  defp create_room(attrs) do
    Room
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: @domain, authorize?: false)
    |> case do
      {:ok, room} -> {:ok, public_room(room)}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  end

  defp compatible_room(room, attrs) do
    expected = Map.take(attrs, [:id, :owner_user_id, :title, :status, :metadata])

    if public_room(room) == expected,
      do: {:ok, expected},
      else: {:error, :storage_conflict}
  end

  defp fetch_room(id) do
    case Ash.get(Room, id, domain: @domain, authorize?: false, not_found_error?: false) do
      {:ok, %Room{} = room} -> {:ok, room}
      {:ok, nil} -> {:error, :room_not_found}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  end

  defp update_room(room, attrs) do
    room
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: @domain, authorize?: false, atomic_upgrade?: false)
    |> case do
      {:ok, updated} -> {:ok, updated}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  end

  defp public_room(room) do
    %{
      id: room.id,
      owner_user_id: room.owner_user_id,
      title: room.title,
      status: room.status,
      metadata: room.metadata
    }
  end

  defp encode_members(members) do
    Enum.reduce_while(members, {:ok, []}, fn member, {:ok, encoded} ->
      case encode_member(member) do
        {:ok, value} -> {:cont, {:ok, [value | encoded]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, encoded} -> {:ok, Enum.reverse(encoded)}
      {:error, _reason} = error -> error
    end
  end

  defp encode_member(member) when is_binary(member) and member != "",
    do: {:ok, %{"kind" => "local", "id" => member}}

  defp encode_member(%Jido.Agent.Address{} = ref),
    do: {:ok, %{"kind" => "agent", "ref" => Address.to_map!(ref)}}

  defp encode_member(_member), do: {:error, :invalid_members}

  defp members(room) do
    room.members
    |> Map.get("items", [])
    |> Enum.map(fn
      %{"kind" => "local", "id" => id} -> id
      %{"kind" => "agent", "ref" => ref} -> Address.from_map!(ref)
    end)
  end

  defp append_selected_message(message) do
    payload = Message.to_map(message)

    case Ash.get(RoomMessage, message.id,
           domain: @domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} -> create_message(message, payload)
      {:ok, %{payload: ^payload}} -> {:ok, message}
      {:ok, _record} -> {:error, :message_conflict}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  end

  defp create_message(message, payload) do
    with {:ok, links} <- History.reply_links(message) do
      attrs =
        Map.merge(links, %{
          id: message.id,
          room_id: message.room_id,
          sequence: next_sequence(message.room_id),
          payload: payload,
          search_text: Message.fallback_text(message),
          author_key: History.author_key(message.actor.kind, message.actor.id),
          occurred_at_ms: message_time(message)
        })

      case insert_message(attrs, History.mentions(payload)) do
        :ok -> {:ok, message}
        {:error, _reason} = error -> error
      end
    end
  end

  defp insert_message(attrs, principal_keys) do
    result =
      Ash.transact([RoomMessage, MessageMention], fn ->
        with {:ok, record} <- create_record(RoomMessage, attrs),
             :ok <- Search.index_message(record),
             :ok <- record_reply(record) do
          insert_mentions(record, principal_keys)
        end
      end)

    case result do
      {:ok, :ok} -> :ok
      {:error, _error} -> {:error, :chat_storage_error}
    end
  end

  defp record_reply(%RoomMessage{thread_id: nil}), do: :ok

  defp record_reply(%RoomMessage{} = record) do
    with {:ok, root} <- Ash.get(RoomMessage, record.thread_id, domain: @domain, authorize?: false),
         {:ok, _root} <-
           Ash.update(root, %{thread_activity_sequence: record.sequence},
             action: :record_reply,
             domain: @domain,
             authorize?: false
           ) do
      :ok
    end
  end

  defp insert_mentions(record, principal_keys) do
    Enum.reduce_while(principal_keys, :ok, fn key, :ok ->
      case create_record(MessageMention, %{
             room_id: record.room_id,
             principal_key: key,
             sequence: record.sequence,
             message_id: record.id
           }) do
        {:ok, _mention} -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp create_record(resource, attrs) do
    case Ash.create(resource, attrs, action: :create, domain: @domain, authorize?: false) do
      {:ok, _record} = result -> result
      {:error, _error} -> {:error, :chat_storage_error}
    end
  end

  defp next_sequence(room_id) do
    RoomMessage
    |> Ash.Query.filter(room_id == ^room_id)
    |> Ash.Query.sort(sequence: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read!(domain: @domain, authorize?: false)
    |> case do
      [%{sequence: sequence}] -> sequence + 1
      [] -> 1
    end
  end

  defp message_time(%{timestamp: timestamp}) when is_binary(timestamp) do
    case DateTime.from_iso8601(timestamp) do
      {:ok, datetime, _offset} -> DateTime.to_unix(datetime, :millisecond)
      _error -> System.system_time(:millisecond)
    end
  end

  defp message_time(_message), do: System.system_time(:millisecond)

  defp message_limit(opts) do
    case Keyword.get(opts, :limit) do
      nil -> {:ok, nil}
      value when is_integer(value) and value > 0 -> {:ok, value}
      _value -> {:error, :invalid_limit}
    end
  end

  defp rollback(reason) do
    Process.put(@transaction_error_key, reason)
    Ash.DataLayer.rollback(@resources, reason)
  end
end
