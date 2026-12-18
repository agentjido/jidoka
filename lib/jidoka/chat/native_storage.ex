defmodule Jidoka.Chat.NativeStorage do
  @moduledoc false

  require Ash.Query

  alias Jido.Chat.Message
  alias Jido.Chat.Runtime.Room.{Declaration, HistoryRecord, Record}
  alias Jido.Chat.Runtime.Room.Membership, as: NativeMembership
  alias Jido.Chat.Runtime.Signal.Room.Message, as: MessageSignal
  alias Jido.Chat.Runtime.Storage, as: Native
  alias Jidoka.Chat.{Domain, History, Membership, NativeRuntime, RoomMessage, Rooms, RoomSettings}

  use Native.Adapter,
    capabilities: [
      Native.Rooms,
      Native.RoomDeclarations,
      Native.Memberships,
      Native.History
    ]

  @opts [domain: Domain, authorize?: false]
  @api_required {:error, :chat_api_required}

  @impl Native.Rooms
  def get_room(_resource, id) do
    with_record(settings(id), &room_record/1)
  end

  @impl Native.Rooms
  def list_rooms(_resource, opts) do
    limit = Keyword.get(opts, :limit, 100)
    kind = Keyword.get(opts, :kind)
    after_id = Keyword.get(opts, :after)

    with {:ok, cursor} <- room_cursor(after_id) do
      RoomSettings
      |> room_kind(kind)
      |> after_room(cursor)
      |> Ash.Query.load(:room)
      |> Ash.Query.sort([{:"room.inserted_at", :asc}, :room_id])
      |> Ash.Query.limit(limit)
      |> read_many(&room_record/1)
    end
  end

  @impl Native.RoomDeclarations
  def get_room_declaration(_resource, id), do: with_record(settings(id), &declaration/1)

  @impl Native.RoomDeclarations
  def list_room_declarations(_resource) do
    RoomSettings
    |> Ash.Query.load(:room)
    |> Ash.Query.sort(:room_id)
    |> read_many(&declaration/1)
  end

  @impl Native.Memberships
  def get_membership(resource, id, key) do
    with {:ok, members} <- list_memberships(resource, id, []) do
      {:ok, Enum.find(members, &(&1.member_key == key))}
    end
  end

  @impl Native.Memberships
  def list_memberships(_resource, id, opts) do
    requested = Keyword.get(opts, :status)

    with {:ok, records} <-
           Membership
           |> Ash.Query.filter(room_id == ^id)
           |> member_status(requested)
           |> read_many(&membership_record/1) do
      after_key = Keyword.get(opts, :after, "")
      limit = Keyword.get(opts, :limit, length(records))

      {:ok,
       records
       |> Enum.sort_by(& &1.member_key)
       |> Enum.drop_while(&(&1.member_key <= after_key))
       |> Enum.take(limit)}
    end
  end

  @impl Native.History
  def get_history(_resource, room, id), do: with_record(message(room, id), &history_record/1)

  @impl Native.History
  def last_history_sequence(_resource, room) do
    RoomMessage
    |> Ash.Query.filter(room_id == ^room)
    |> Ash.Query.sort(sequence: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one(@opts)
    |> case do
      {:ok, nil} -> {:ok, 0}
      {:ok, record} -> {:ok, record.sequence}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  end

  @impl Native.History
  def list_history(_resource, room, opts) do
    before = opts[:before]
    after_id = opts[:after]
    thread = opts[:thread_id]
    latest = Keyword.get(opts, :latest, false) or not is_nil(before)
    limit = Keyword.get(opts, :limit, 100)

    with {:ok, lower} <- history_cursor(room, after_id),
         {:ok, upper} <- history_cursor(room, before),
         {:ok, records} <-
           RoomMessage
           |> Ash.Query.filter(room_id == ^room)
           |> thread_filter(thread)
           |> history_range(lower, upper)
           |> Ash.Query.sort(sequence: if(latest, do: :desc, else: :asc))
           |> Ash.Query.limit(limit)
           |> read_many(&history_record/1) do
      {:ok, if(latest, do: Enum.reverse(records), else: records)}
    end
  end

  @impl Native.Rooms
  def insert_room(_resource, _record), do: @api_required

  @impl Native.Rooms
  def update_room(_resource, _id, _revision, _record), do: @api_required

  @impl Native.Rooms
  def delete_room(_resource, _id, _revision), do: @api_required

  @impl Native.RoomDeclarations
  def insert_room_declaration(_resource, _record), do: @api_required

  @impl Native.RoomDeclarations
  def update_room_declaration(_resource, _id, _revision, _record), do: @api_required

  @impl Native.RoomDeclarations
  def delete_room_declaration(_resource, _id, _revision), do: @api_required

  @impl Native.Memberships
  def insert_membership(_resource, _record), do: @api_required

  @impl Native.Memberships
  def update_membership(_resource, _id, _key, _revision, _record), do: @api_required

  @impl Native.History
  def insert_history(_resource, _record), do: @api_required

  defp settings(id) do
    Ash.get(RoomSettings, id, [load: :room, not_found_error?: false] ++ @opts)
  end

  defp room_record(settings) do
    Record.new(%{
      id: settings.room_id,
      kind: if(settings.kind == :dm, do: :direct, else: :group),
      name: settings.room.title,
      revision: settings.revision,
      inserted_at: settings.room.inserted_at,
      updated_at: settings.room.updated_at
    })
  end

  defp declaration(settings) do
    Declaration.new(%{
      room_id: settings.room_id,
      definition_key: settings.definition_key,
      desired: if(settings.room.status == :open, do: :running, else: :stopped),
      revision: settings.revision,
      inserted_at: settings.room.inserted_at,
      updated_at: settings.room.updated_at
    })
  end

  defp room_cursor(nil), do: {:ok, nil}

  defp room_cursor(id) do
    case settings(id) do
      {:ok, %{room: room}} -> {:ok, room}
      {:ok, nil} -> {:error, :invalid_room_cursor}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  end

  defp room_kind(query, nil), do: query
  defp room_kind(query, :direct), do: Ash.Query.filter(query, kind == :dm)
  defp room_kind(query, :group), do: Ash.Query.filter(query, kind == :group)
  defp room_kind(query, _kind), do: Ash.Query.filter(query, false)

  defp after_room(query, nil), do: query

  defp after_room(query, room) do
    Ash.Query.filter(
      query,
      room.inserted_at > ^room.inserted_at or
        (room.inserted_at == ^room.inserted_at and room_id > ^room.id)
    )
  end

  defp member_status(query, :active), do: Ash.Query.filter(query, active)
  defp member_status(query, :revoked), do: Ash.Query.filter(query, not active)
  defp member_status(query, :suspended), do: Ash.Query.filter(query, false)
  defp member_status(query, nil), do: query

  defp membership_record(record) do
    with {:ok, member} <- native_identity(Rooms.identity(record.principal_key)) do
      status = if record.active, do: :active, else: :revoked
      NativeMembership.new(%{room_id: record.room_id, member: member, status: status})
    end
  end

  defp native_identity({:agent, id}), do: Jido.agent_address(Jidoka.Jido, id)
  defp native_identity({:human, id}), do: {:ok, "human:" <> id}
  defp native_identity({kind, id}), do: {:ok, Atom.to_string(kind) <> ":" <> id}

  defp message(room, id) do
    RoomMessage
    |> Ash.Query.filter(room_id == ^room and id == ^id)
    |> Ash.read_one(@opts)
  end

  defp history_cursor(_room, nil), do: {:ok, nil}

  defp history_cursor(room, id) do
    case message(room, id) do
      {:ok, %{sequence: sequence}} -> {:ok, sequence}
      {:ok, nil} -> {:error, :invalid_history_cursor}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  end

  defp thread_filter(query, nil), do: query
  defp thread_filter(query, thread), do: Ash.Query.filter(query, thread_id == ^thread)

  defp history_range(query, lower, upper) do
    query = if lower, do: Ash.Query.filter(query, sequence > ^lower), else: query
    if upper, do: Ash.Query.filter(query, sequence < ^upper), else: query
  end

  defp history_record(record) do
    message = Message.from_map(record.payload)
    message = %{message | thread_id: record.thread_id, reply_to_id: record.reply_to_id}

    with {:ok, room} <- NativeRuntime.room_address(record.room_id),
         {:ok, author} <- native_identity({message.actor.kind, message.actor.id}),
         {:ok, mentions} <- mentions(record.payload),
         {:ok, signal} <-
           MessageSignal.new(
             %{
               "room" => room,
               "sequence" => record.sequence,
               "author" => author,
               "message" => Message.to_map(message),
               "mentions" => mentions
             },
             id: record.id,
             time: DateTime.to_iso8601(record.inserted_at)
           ) do
      HistoryRecord.new(%{
        room_id: record.room_id,
        message_id: record.id,
        sequence: record.sequence,
        thread_id: record.thread_id,
        signal: signal,
        inserted_at: record.inserted_at
      })
    end
  end

  defp mentions(payload) do
    payload
    |> History.mentions()
    |> Enum.reduce_while({:ok, []}, fn key, {:ok, refs} ->
      case native_identity(Rooms.identity(key)) do
        {:ok, ref} -> {:cont, {:ok, [ref | refs]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp with_record({:ok, nil}, _convert), do: {:ok, nil}
  defp with_record({:ok, record}, convert), do: convert.(record)
  defp with_record({:error, _reason}, _convert), do: {:error, :chat_storage_error}

  defp read_many(query, convert) do
    case Ash.read(query, @opts) do
      {:ok, rows} ->
        convert_rows(rows, convert)

      {:error, _reason} ->
        {:error, :chat_storage_error}
    end
  end

  defp convert_rows(rows, convert) do
    rows
    |> Enum.reduce_while({:ok, []}, fn row, {:ok, values} ->
      case convert.(row) do
        {:ok, value} -> {:cont, {:ok, [value | values]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, values} -> {:ok, Enum.reverse(values)}
      error -> error
    end
  end
end
