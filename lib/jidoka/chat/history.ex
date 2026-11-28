defmodule Jidoka.Chat.History do
  @moduledoc false

  require Ash.Query

  alias Jido.Chat.Message

  alias Jidoka.Chat.{
    Attachments,
    Domain,
    Interaction,
    MessageMention,
    RoomMessage,
    Search,
    Summaries
  }

  @read_opts [domain: Domain, authorize?: false]
  @page_size 20
  @max_page_size 50
  @history_bytes 4_000
  @trigger_bytes 4_000
  @excerpt_bytes 1_000
  @room_message_bytes 16_000

  @doc "Reads the requested page of room history."
  def read(room_id, _principal, {:message, id}) do
    with {:ok, record} <- get(room_id, id) do
      message = Message.from_map(record.payload)
      {:ok, %{message | thread_id: record.thread_id, reply_to_id: record.reply_to_id}}
    end
  end

  def read(room_id, _principal, {:message_view, id}) do
    with {:ok, record} <- get(room_id, id), do: {:ok, excerpt(record, :full)}
  end

  def read(room_id, principal, {:attachment, message_id, attachment_id}) do
    with {:ok, message} <- read(room_id, principal, {:message, message_id}) do
      Attachments.fetch(message, attachment_id)
    end
  end

  def read(room_id, _principal, {:timeline, opts}), do: page(room_id, :timeline, opts)
  def read(room_id, _principal, {:room, opts}), do: page(room_id, :room, opts)
  def read(room_id, _principal, {:search, terms, opts}), do: Search.read(room_id, terms, opts)

  def read(room_id, principal, {:threads, opts}) do
    with {:ok, _limit} <- options(opts, [:limit, :before, :after, :mine]),
         {:ok, scope} <- thread_list_scope(principal, Keyword.get(opts, :mine, false)),
         {:ok, page} <- page(room_id, scope, Keyword.delete(opts, :mine)) do
      {:ok, %{threads: page.messages, next: page.next, direction: page.direction}}
    end
  end

  def read(room_id, _principal, {:thread, root_id, opts}) do
    with {:ok, root} <- root(room_id, root_id),
         {:ok, replies} <- page(room_id, {:thread, root.id}, opts) do
      {:ok, Map.put(replies, :root, thread_excerpt(root))}
    end
  end

  def read(room_id, _principal, {:window, id, opts}) do
    with {:ok, anchor} <- get(room_id, id),
         {:ok, limit} <- options(opts, [:limit]),
         scope = scope(anchor),
         {:ok, before} <- page(room_id, scope, limit: limit, before: cursor(anchor, scope)),
         {:ok, remaining} <- page(room_id, scope, limit: limit, after: cursor(anchor, scope)) do
      {:ok, %{anchor: excerpt(anchor), before: before, after: remaining}}
    end
  end

  def read(room_id, principal, {:activity, kind, opts})
      when kind in [:authored, :replies, :mentions] do
    with {:ok, _limit} <- options(opts, [:limit, :before, :after, :thread_id]),
         {:ok, thread_id} <- activity_thread(room_id, opts[:thread_id]) do
      page(room_id, {kind, principal, thread_id}, Keyword.delete(opts, :thread_id))
    end
  end

  def read(room_id, principal, {:context, id}), do: context(room_id, principal, id, nil)

  def read(room_id, principal, {:context, id, :room}), do: context(room_id, principal, id, :room)

  def read(_room_id, _principal, _request), do: {:error, :invalid_history_query}

  defp context(room_id, principal, id, requested_scope) do
    with {:ok, trigger} <- get(room_id, id),
         scope = requested_scope || scope(trigger),
         {:ok, anchors} <- anchors(trigger),
         {:ok, summary} <- Summaries.latest(room_id, trigger.thread_id, trigger.sequence),
         {:ok, recent} <- read_page(room_id, scope, :before, trigger.sequence, @page_size + 1),
         {:ok, relevant} <- recent_activity(trigger, principal) do
      budget = @history_bytes - if(summary, do: byte_size(summary.text), else: 0)
      {context, omitted?} = context_excerpt(anchors ++ relevant ++ recent, budget)

      trigger_bytes =
        if principal == "agent:operator", do: @room_message_bytes, else: @trigger_bytes

      {:ok,
       %{
         room_id: room_id,
         thread_id: trigger.thread_id,
         trigger: excerpt(trigger, trigger_bytes, :context),
         summary: summary,
         history: Enum.sort_by(context, & &1.sequence),
         older: older_cursor(trigger, scope, recent, context),
         omitted?: omitted? or length(recent) > @page_size
       }}
    end
  end

  defp thread_list_scope(_principal, false), do: {:ok, :threads}
  defp thread_list_scope(principal, true), do: {:ok, {:threads, principal}}
  defp thread_list_scope(_principal, _invalid), do: {:error, :invalid_history_query}

  @doc "Builds a short excerpt for a search result."
  def search_excerpt(record), do: excerpt(record)

  @doc "Reads the messages used as summary sources."
  def summary_sources(room, thread, after_sequence) do
    with {:ok, thread} <- activity_thread(room, thread),
         scope = if(thread, do: {:thread, thread}, else: :timeline),
         {:ok, messages} <- read_page(room, scope, :after, after_sequence, @page_size) do
      {:ok, Enum.map(messages, &excerpt(&1, 500, :context))}
    end
  end

  @doc "Gets the stored key for the message author."
  def author_key(kind, id), do: Atom.to_string(kind) <> ":" <> id

  @doc "Gets the mentions in the message."
  def mentions(payload) do
    case get_in(payload, ["metadata", "mentions"]) do
      values when is_list(values) ->
        values
        |> Enum.take(50)
        |> Enum.flat_map(fn
          %{"kind" => kind, "id" => id}
          when kind in ["human", "agent"] and is_binary(id) and byte_size(id) in 1..255 ->
            [kind <> ":" <> id]

          _invalid ->
            []
        end)
        |> Enum.uniq()

      _missing ->
        []
    end
  end

  @doc "Lists the links to messages that this reply refers to."
  def reply_links(%Message{thread_id: nil, reply_to_id: nil}), do: {:ok, %{thread_id: nil}}

  def reply_links(%Message{} = message) do
    with {:ok, parent} <- optional_message(message.room_id, message.reply_to_id),
         thread_id = thread_id(message.thread_id, parent),
         {:ok, _root} <- root(message.room_id, thread_id),
         true <- is_nil(parent) or (parent.thread_id || parent.id) == thread_id do
      {:ok,
       %{
         thread_id: thread_id,
         reply_to_id: message.reply_to_id,
         reply_author_key: parent && parent.author_key
       }}
    else
      {:error, :chat_storage_error} = error -> error
      _invalid -> {:error, :invalid_reply}
    end
  end

  defp thread_id(nil, %RoomMessage{} = parent), do: parent.thread_id || parent.id
  defp thread_id(id, _parent), do: id

  defp root(room_id, id) do
    case get(room_id, id) do
      {:ok, %RoomMessage{thread_id: nil, reply_to_id: nil} = root} -> {:ok, root}
      {:ok, _reply} -> {:error, :thread_not_found}
      {:error, :message_not_found} -> {:error, :thread_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp optional_message(_room_id, nil), do: {:ok, nil}
  defp optional_message(room_id, id), do: get(room_id, id)

  defp activity_thread(_room_id, nil), do: {:ok, nil}

  defp activity_thread(room_id, id) do
    with {:ok, root} <- root(room_id, id), do: {:ok, root.id}
  end

  defp get(room_id, id) when is_binary(id) and byte_size(id) <= 255 do
    RoomMessage
    |> Ash.Query.filter(room_id == ^room_id and id == ^id)
    |> Ash.read_one(@read_opts)
    |> case do
      {:ok, nil} -> {:error, :message_not_found}
      {:ok, record} -> {:ok, record}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  end

  defp get(_room_id, _id), do: {:error, :message_not_found}

  defp page(room_id, scope, opts) do
    with {:ok, limit} <- options(opts, [:limit, :before, :after]),
         {:ok, direction, position} <- position(room_id, scope, opts),
         {:ok, records} <- read_page(room_id, scope, direction, position, limit + 1) do
      {page, remaining} = Enum.split(records, limit)
      next = if remaining != [], do: cursor(List.last(page), scope)
      page = if direction == :before, do: Enum.reverse(page), else: page

      result = %{
        messages: Enum.map(page, &page_excerpt(&1, scope)),
        next: next,
        direction: direction
      }

      {:ok, with_resume_cursor(result, room_id, scope, page, position)}
    end
  end

  defp with_resume_cursor(result, room_id, :room, page, position) do
    sequence =
      case List.last(page) do
        %{sequence: sequence} -> sequence
        nil when result.direction == :after -> position
        nil -> 0
      end

    Map.put(result, :resume, encode_cursor(room_id, :room, sequence))
  end

  defp with_resume_cursor(result, _room_id, _scope, _page, _position), do: result

  defp options(opts, allowed) do
    if Keyword.keyword?(opts) and Keyword.keys(opts) -- allowed == [] do
      case Keyword.get(opts, :limit, @page_size) do
        size when is_integer(size) and size in 1..@max_page_size -> {:ok, size}
        _invalid -> {:error, :invalid_limit}
      end
    else
      {:error, :invalid_history_query}
    end
  end

  defp position(room_id, scope, opts) do
    case {Keyword.get(opts, :before), Keyword.get(opts, :after)} do
      {nil, nil} ->
        {:ok, :before, nil}

      {cursor, nil} ->
        parse_cursor(cursor, room_id, scope, :before)

      {nil, cursor} ->
        parse_cursor(cursor, room_id, scope, :after)

      _invalid ->
        {:error, :invalid_history_cursor}
    end
  end

  defp parse_cursor(cursor, room_id, scope, direction)
       when is_binary(cursor) and byte_size(cursor) <= 2_048 do
    key = cursor_scope(scope)

    with {:ok, bytes} <- Base.url_decode64(cursor, padding: false),
         {:ok, [1, ^room_id, ^key, sequence]} <- Jason.decode(bytes),
         true <- is_integer(sequence) and sequence in 0..9_223_372_036_854_775_807,
         true <- sequence != 0 or scope == :room do
      {:ok, direction, sequence}
    else
      _invalid -> {:error, :invalid_history_cursor}
    end
  end

  defp parse_cursor(_cursor, _room_id, _scope, _direction), do: {:error, :invalid_history_cursor}

  defp read_page(room_id, {:mentions, key, thread}, direction, position, size) do
    MessageMention
    |> Ash.Query.filter(room_id == ^room_id and principal_key == ^key)
    |> filter_mention_thread(thread)
    |> Ash.Query.load(:message)
    |> query_page(direction, position, size)
    |> case do
      {:ok, records} -> {:ok, Enum.map(records, & &1.message)}
      {:error, _reason} = error -> error
    end
  end

  defp read_page(room_id, {:threads, principal}, direction, position, size) do
    RoomMessage
    |> Ash.Query.filter(
      author_key == ^principal or exists(mentions, principal_key == ^principal) or
        exists(
          thread_replies,
          room_id == ^room_id and
            (author_key == ^principal or reply_author_key == ^principal or
               exists(mentions, principal_key == ^principal))
        )
    )
    |> thread_list_page(room_id, direction, position, size)
  end

  defp read_page(room_id, :threads, direction, position, size),
    do: thread_list_page(RoomMessage, room_id, direction, position, size)

  defp read_page(room_id, scope, direction, position, size) do
    RoomMessage
    |> Ash.Query.filter(room_id == ^room_id)
    |> filter_scope(scope)
    |> query_page(direction, position, size)
  end

  defp thread_list_page(query, room_id, direction, position, size) do
    query
    |> Ash.Query.filter(room_id == ^room_id and not is_nil(thread_activity_sequence))
    |> filter_thread_activity(direction, position)
    |> Ash.Query.sort(thread_activity_sequence: if(direction == :before, do: :desc, else: :asc))
    |> Ash.Query.limit(size)
    |> read_records()
  end

  defp query_page(query, direction, position, size) do
    query
    |> filter_sequence(direction, position)
    |> Ash.Query.sort(sequence: if(direction == :before, do: :desc, else: :asc))
    |> Ash.Query.limit(size)
    |> read_records()
  end

  defp read_records(query) do
    query
    |> Ash.read(@read_opts)
    |> case do
      {:ok, records} -> {:ok, records}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  end

  defp filter_scope(query, :room), do: query
  defp filter_scope(query, :timeline), do: Ash.Query.filter(query, is_nil(thread_id))
  defp filter_scope(query, {:thread, id}), do: Ash.Query.filter(query, thread_id == ^id)

  defp filter_scope(query, {:authored, key, thread}),
    do: query |> Ash.Query.filter(author_key == ^key) |> filter_thread(thread)

  defp filter_scope(query, {:replies, key, thread}),
    do: query |> Ash.Query.filter(reply_author_key == ^key) |> filter_thread(thread)

  defp filter_thread(query, nil), do: query
  defp filter_thread(query, :timeline), do: Ash.Query.filter(query, is_nil(thread_id))
  defp filter_thread(query, id), do: Ash.Query.filter(query, thread_id == ^id)

  defp filter_mention_thread(query, nil), do: query

  defp filter_mention_thread(query, :timeline),
    do: Ash.Query.filter(query, is_nil(message.thread_id))

  defp filter_mention_thread(query, id), do: Ash.Query.filter(query, message.thread_id == ^id)

  defp filter_sequence(query, _direction, nil), do: query

  defp filter_sequence(query, :before, position),
    do: Ash.Query.filter(query, sequence < ^position)

  defp filter_sequence(query, :after, position), do: Ash.Query.filter(query, sequence > ^position)

  defp filter_thread_activity(query, _direction, nil), do: query

  defp filter_thread_activity(query, :before, position),
    do: Ash.Query.filter(query, thread_activity_sequence < ^position)

  defp filter_thread_activity(query, :after, position),
    do: Ash.Query.filter(query, thread_activity_sequence > ^position)

  defp scope(%RoomMessage{thread_id: nil}), do: :timeline
  defp scope(%RoomMessage{thread_id: id}), do: {:thread, id}

  defp cursor(record, scope) do
    position =
      if scope == :threads or match?({:threads, _}, scope),
        do: record.thread_activity_sequence,
        else: record.sequence

    encode_cursor(record.room_id, scope, position)
  end

  defp encode_cursor(room_id, scope, position) do
    [1, room_id, cursor_scope(scope), position]
    |> Jason.encode!()
    |> Base.url_encode64(padding: false)
  end

  defp cursor_scope(:room), do: ["room"]
  defp cursor_scope(:timeline), do: ["timeline"]
  defp cursor_scope(:threads), do: ["threads"]
  defp cursor_scope({kind, key}), do: [Atom.to_string(kind), key]
  defp cursor_scope({kind, key, thread}), do: [Atom.to_string(kind), key, thread]

  defp anchors(trigger) do
    [trigger.reply_to_id, trigger.thread_id]
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.reduce_while({:ok, []}, fn id, {:ok, records} ->
      case get(trigger.room_id, id) do
        {:ok, record} -> {:cont, {:ok, [record | records]}}
        {:error, :message_not_found} -> {:cont, {:ok, records}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, records} -> {:ok, Enum.reverse(records)}
      error -> error
    end
  end

  defp recent_activity(trigger, principal) do
    thread = trigger.thread_id || :timeline

    [:mentions, :replies, :authored]
    |> Enum.reduce_while({:ok, []}, fn kind, {:ok, records} ->
      scope = {kind, principal, thread}

      case read_page(trigger.room_id, scope, :before, trigger.sequence, @page_size) do
        {:ok, matches} -> {:cont, {:ok, matches ++ records}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, records} -> {:ok, Enum.sort_by(records, & &1.sequence, :desc)}
      error -> error
    end
  end

  defp older_cursor(trigger, scope, recent, context) do
    included = MapSet.new(context, & &1.id)
    {prefix, remaining} = Enum.split_while(recent, &MapSet.member?(included, &1.id))

    if remaining != [], do: cursor(List.last(prefix) || trigger, scope)
  end

  defp context_excerpt(records, budget) do
    unique = Enum.uniq_by(records, & &1.id)

    {history, _remaining, truncated?} =
      unique
      |> Enum.take(@page_size)
      |> Enum.reduce({[], budget, false}, fn record, {excerpts, budget, truncated?} ->
        if budget == 0 do
          {excerpts, budget, true}
        else
          item = excerpt(record, min(@excerpt_bytes, budget), :context)
          {[item | excerpts], budget - byte_size(item.text), truncated? or item.truncated?}
        end
      end)

    {history, truncated? or length(unique) > @page_size}
  end

  defp excerpt(record, limit \\ @excerpt_bytes, mode \\ :view) do
    message = Message.from_map(record.payload)
    card = if mode == :view, do: Interaction.card(message)

    full_text =
      if card,
        do:
          Attachments.text(%{message | content: Enum.reject(message.content, &(&1.card == card))}),
        else: Attachments.text(message)

    text = if limit == :full, do: full_text, else: utf8_prefix(full_text, limit)

    view = %{
      id: record.id,
      sequence: record.sequence,
      thread_id: record.thread_id,
      reply_to_id: record.reply_to_id,
      author: %{kind: message.actor.kind, id: message.actor.id},
      text: text,
      timestamp: record_timestamp(record),
      attachments: Attachments.describe(message),
      truncated?: byte_size(text) < byte_size(full_text)
    }

    if card, do: Map.put(view, :interaction, Interaction.describe(card)), else: view
  end

  defp record_timestamp(%{occurred_at_ms: milliseconds}) do
    case DateTime.from_unix(milliseconds, :millisecond) do
      {:ok, time} -> DateTime.to_iso8601(time)
      {:error, _reason} -> nil
    end
  end

  defp record_timestamp(_record), do: nil

  defp page_excerpt(record, :timeline), do: thread_excerpt(record)
  defp page_excerpt(record, :threads), do: thread_excerpt(record)
  defp page_excerpt(record, {:threads, _principal}), do: thread_excerpt(record)
  defp page_excerpt(record, :room), do: excerpt(record, @room_message_bytes)
  defp page_excerpt(record, _scope), do: excerpt(record)

  defp thread_excerpt(record) do
    Map.merge(excerpt(record), %{
      reply_count: record.thread_reply_count,
      last_activity_sequence: record.thread_activity_sequence || record.sequence
    })
  end

  @doc "Truncates text to a byte limit at a valid UTF-8 boundary."
  def utf8_prefix(text, count) when byte_size(text) <= count, do: text

  def utf8_prefix(text, count) do
    case :unicode.characters_to_binary(binary_part(text, 0, count)) do
      bytes when is_binary(bytes) -> bytes
      {:incomplete, prefix, _rest} -> prefix
    end
  end
end
