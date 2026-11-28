defmodule Jidoka.Chat.Summaries do
  @moduledoc false

  require Ash.Query

  alias Jidoka.Chat.{Domain, History, Rooms, Summary}

  @opts [domain: Domain, authorize?: false]

  @doc "Reads the most recent summary for the selected conversation."
  def latest(room, thread, before \\ nil) do
    Summary
    |> Ash.Query.filter(room_id == ^room and scope == ^scope(thread))
    |> before_sequence(before)
    |> Ash.Query.sort(revision: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one(@opts)
    |> case do
      {:ok, nil} -> {:ok, nil}
      {:ok, summary} -> {:ok, view(summary)}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  end

  @doc "Reads the messages for the next summary batch."
  def batch(room, thread) when is_binary(thread) or is_nil(thread) do
    with {:ok, summary} <- latest(room, thread),
         boundary = if(summary, do: summary.last_sequence, else: 0),
         {:ok, messages} <- History.summary_sources(room, thread, boundary) do
      {:ok,
       %{
         summary: summary,
         revision: if(summary, do: summary.revision, else: 0),
         messages: messages
       }}
    end
  end

  def batch(_room, _thread), do: {:error, :invalid_chat_summary}

  @doc "Refreshes the summary for history before the specified point."
  def refresh_before(room, "timeline", sequence), do: refresh(room, nil, sequence)
  def refresh_before(room, "thread:" <> thread, sequence), do: refresh(room, thread, sequence)

  defp refresh(room, thread, sequence) do
    with {:ok, %{messages: messages} = batch} when length(messages) == 20 <- batch(room, thread),
         true <- List.last(messages).sequence < sequence do
      ids = Enum.map(messages, & &1.id)
      save(room, thread, batch.revision, ids, extract_notes(batch))
    else
      _not_ready -> :ok
    end
  end

  defp extract_notes(batch) do
    messages = batch.messages
    previous = if batch.summary, do: [History.utf8_prefix(batch.summary.text, 500)], else: []

    samples =
      ([hd(messages)] ++ Enum.take(messages, -2))
      |> Enum.uniq_by(& &1.text)
      |> Enum.map(fn message ->
        "Message #{message.sequence} — " <> History.utf8_prefix(message.text, 200)
      end)

    Enum.join(previous ++ samples, "\n")
  end

  @doc "Stores a summary and its source range."
  def save(room, thread, revision, ids, text)
      when is_integer(revision) and is_list(ids) and is_binary(text) and
             byte_size(text) in 1..1_500 do
    Rooms.transact(room, fn ->
      with true <- String.valid?(text) and not String.contains?(text, <<0>>),
           {:ok, %{revision: ^revision, messages: [_first | _] = messages} = batch} <-
             batch(room, thread),
           true <- Enum.map(messages, & &1.id) == ids,
           {:ok, summary} <- insert(room, thread, batch, text, ids) do
        {:ok, view(summary)}
      else
        {:ok, _batch} -> {:error, :summary_conflict}
        false -> {:error, :invalid_chat_summary}
        {:error, _reason} = error -> error
      end
    end)
  end

  def save(_room, _thread, _revision, _ids, _text), do: {:error, :invalid_chat_summary}

  defp insert(room, thread, batch, text, ids) do
    first = if batch.summary, do: batch.summary.first_sequence, else: hd(batch.messages).sequence

    attrs = %{
      room_id: room,
      scope: scope(thread),
      revision: batch.revision + 1,
      first_sequence: first,
      last_sequence: List.last(batch.messages).sequence,
      text: text,
      sources: %{"message_ids" => ids}
    }

    case Ash.create(Summary, attrs, [action: :create] ++ @opts) do
      {:ok, summary} -> {:ok, summary}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  end

  defp view(summary),
    do: Map.take(summary, [:revision, :first_sequence, :last_sequence, :text, :sources])

  defp before_sequence(query, nil), do: query
  defp before_sequence(query, before), do: Ash.Query.filter(query, last_sequence < ^before)

  defp scope(nil), do: "timeline"
  defp scope(thread), do: "thread:" <> thread
end
