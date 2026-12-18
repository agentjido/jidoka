defmodule Jidoka.Chat.Search do
  @moduledoc false

  alias Ecto.Adapters.SQL
  alias Jidoka.Chat.{History, Rooms}

  @target Application.compile_env(:jidoka, [:storage, :target], :server)
  @max_sequence 9_223_372_036_854_775_807

  if @target == :desktop do
    @query """
    SELECT m.id, m.sequence, m.thread_id, m.reply_to_id, m.payload
    FROM jidoka_chat_search AS t
    JOIN jidoka_chat_messages AS m ON m.id = t.message_id AND m.room_id = t.room_id
    WHERE t.term = json_extract(?1, '$[0]') AND t.room_id = ?2
      AND NOT EXISTS (
        SELECT 1 FROM json_each(?1) AS word
        WHERE NOT EXISTS (
          SELECT 1 FROM jidoka_chat_search AS term
          WHERE term.room_id = t.room_id AND term.term = word.value AND term.sequence = t.sequence
        )
      )
      AND (?3 IS NULL OR m.thread_id = ?3)
      AND (?4 IS NULL OR m.author_key = ?4)
      AND (?5 IS NULL OR m.occurred_at_ms >= ?5)
      AND (?6 IS NULL OR m.occurred_at_ms < ?6)
      AND (?7 IS NULL OR t.sequence < ?7)
    ORDER BY t.sequence DESC LIMIT ?8
    """

    defp match_query(_room, words), do: Jason.encode!(words)

    @doc "Adds a committed message to the search index."
    def index_message(record) do
      repo = Jidoka.Storage.repo()

      for batch <- Enum.chunk_every(tokens(record.search_text), 100) do
        repo.insert_all(
          "jidoka_chat_search",
          Enum.map(
            batch,
            &%{
              message_id: record.id,
              room_id: record.room_id,
              sequence: record.sequence,
              term: &1
            }
          )
        )
      end

      :ok
    end
  else
    @query """
    SELECT id, sequence, thread_id, reply_to_id, payload
    FROM jidoka_chat_messages
    WHERE to_tsvector('simple', search_text) @@ plainto_tsquery('simple', $1)
      AND room_id = $2
      AND ($3::text IS NULL OR thread_id = $3)
      AND ($4::text IS NULL OR author_key = $4)
      AND ($5::bigint IS NULL OR occurred_at_ms >= $5)
      AND ($6::bigint IS NULL OR occurred_at_ms < $6)
      AND ($7::bigint IS NULL OR sequence < $7)
    ORDER BY sequence DESC LIMIT $8
    """

    defp match_query(_room, words), do: Enum.join(words, " ")

    @doc "Leaves indexing to PostgreSQL when it stores the message."
    def index_message(_record), do: :ok
  end

  @doc "Searches messages in the specified room."
  def read(room_id, terms, opts) do
    with {:ok, words} <- words(terms),
         {:ok, filters} <- filters(opts),
         scope =
           digest([room_id, words, filters.thread, filters.author, filters.from, filters.to]),
         {:ok, before} <- position(filters.before, scope),
         {:ok, %{rows: rows}} <-
           SQL.query(Jidoka.Storage.repo(), @query, [
             match_query(room_id, words),
             room_id,
             filters.thread,
             filters.author,
             filters.from,
             filters.to,
             before,
             filters.limit + 1
           ]) do
      {page, rest} = Enum.split(rows, filters.limit)
      messages = Enum.map(page, &excerpt/1)
      next = if rest != [], do: cursor(scope, List.last(messages).sequence)
      {:ok, %{messages: messages, next: next}}
    else
      {:error, reason} when is_atom(reason) -> {:error, reason}
      _other -> {:error, :chat_storage_error}
    end
  end

  defp excerpt([id, sequence, thread_id, reply_to_id, payload]) do
    payload = if is_binary(payload), do: Jason.decode!(payload), else: payload

    History.search_excerpt(%{
      id: id,
      sequence: sequence,
      thread_id: thread_id,
      reply_to_id: reply_to_id,
      payload: payload
    })
  end

  defp words(terms) when is_binary(terms) and byte_size(terms) in 1..160 do
    if String.valid?(terms) do
      case tokens(terms) do
        words when length(words) in 1..12 -> {:ok, words}
        _invalid -> {:error, :invalid_chat_search}
      end
    else
      {:error, :invalid_chat_search}
    end
  end

  defp words(_terms), do: {:error, :invalid_chat_search}

  defp tokens(text) do
    Regex.scan(~r/[\p{L}\p{N}]+/u, String.downcase(text))
    |> List.flatten()
    |> Enum.uniq()
  end

  defp filters(opts) do
    allowed = [:thread_id, :author, :since, :until, :before, :limit]

    with true <- Keyword.keyword?(opts) and Keyword.keys(opts) -- allowed == [],
         {:ok, author} <- author(opts[:author]),
         thread = opts[:thread_id],
         true <- is_nil(thread) or (is_binary(thread) and byte_size(thread) in 1..255),
         {:ok, from} <- time(opts[:since]),
         {:ok, to} <- time(opts[:until]),
         true <- is_nil(from) or is_nil(to) or from < to,
         limit when is_integer(limit) and limit in 1..20 <- Keyword.get(opts, :limit, 10) do
      {:ok,
       %{thread: thread, author: author, from: from, to: to, before: opts[:before], limit: limit}}
    else
      _invalid -> {:error, :invalid_chat_search}
    end
  end

  defp author(nil), do: {:ok, nil}
  defp author(value), do: Rooms.principal(value)

  defp time(nil), do: {:ok, nil}
  defp time(%DateTime{} = time), do: {:ok, DateTime.to_unix(time, :millisecond)}
  defp time(value) when is_integer(value) and value in 0..@max_sequence, do: {:ok, value}
  defp time(_value), do: {:error, :invalid_chat_search}

  defp digest(value),
    do: :crypto.hash(:sha256, Jason.encode!(value)) |> Base.url_encode64(padding: false)

  defp cursor(scope, sequence),
    do: Jason.encode!([scope, sequence]) |> Base.url_encode64(padding: false)

  defp position(nil, _scope), do: {:ok, nil}

  defp position(cursor, scope) when is_binary(cursor) and byte_size(cursor) <= 128 do
    with {:ok, decoded} <- Base.url_decode64(cursor, padding: false),
         {:ok, [^scope, sequence]} <- Jason.decode(decoded),
         true <- is_integer(sequence) and sequence in 1..@max_sequence do
      {:ok, sequence}
    else
      _invalid -> {:error, :invalid_history_cursor}
    end
  end

  defp position(_cursor, _scope), do: {:error, :invalid_history_cursor}
end
