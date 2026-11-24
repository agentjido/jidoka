defmodule Jidoka.Runtime.Conversation do
  @moduledoc false

  alias Jido.Session, as: NativeSession
  alias Jido.Thread
  alias Jidoka.Runtime.Sessions.{Domain, Session, Store, ThreadCodec}

  @options [domain: Domain, authorize?: false]

  def attributes(attrs) when is_list(attrs) do
    if Keyword.keyword?(attrs), do: attributes(Map.new(attrs)), else: {:error, :invalid_session}
  end

  def attributes(attrs) when is_map(attrs) and not is_struct(attrs) do
    attrs =
      Map.new(attrs, fn
        {"title", value} -> {:title, value}
        {"metadata", value} -> {:metadata, value}
        pair -> pair
      end)

    title = Map.get(attrs, :title, "New conversation")
    metadata = Map.get(attrs, :metadata, %{})

    with true <- Map.keys(attrs) -- [:title, :metadata] == [],
         true <- is_binary(title) and String.valid?(title) and String.length(title) in 1..200,
         true <- is_map(metadata) and not is_struct(metadata),
         {:ok, metadata} <- Jidoka.Runtime.Store.canonical(metadata) do
      {:ok, %{title: title, metadata: metadata}}
    else
      _ -> {:error, :invalid_session}
    end
  end

  def attributes(_attrs), do: {:error, :invalid_session}

  def create(inbox, attrs) do
    id = "session_" <> Jido.Id.uuid7()
    session = NativeSession.new(id: id, metadata: attrs.metadata)

    values =
      Map.merge(attrs, %{
        id: id,
        agent_id: inbox.agent_id,
        agent_stream_version: inbox.definition_version,
        agent_definition_version: inbox.definition_version,
        document: NativeSession.encode(session),
        revision: session.rev
      })

    with {:ok, saved} <-
           Ash.create(Session, values, Keyword.put(@options, :action, :create)) |> normalize() do
      Store.load_public_session(saved)
    end
  end

  def get_record(id) when is_binary(id) do
    case Ash.get(Session, id, @options ++ [not_found_error?: false]) |> normalize() do
      {:ok, nil} -> {:error, :session_not_found}
      result -> result
    end
  end

  def get_record(_id), do: {:error, :session_not_found}

  def close(%Session{status: :closed} = record), do: Store.load_public_session(record)

  def close(%Session{document: nil} = record), do: close(record, %{})

  def close(%Session{} = record) do
    with {:ok, session} <- decode(record) do
      session = NativeSession.close(session)
      close(record, %{document: NativeSession.encode(session), revision: session.rev})
    end
  end

  def submission(%{session_id: nil}), do: {:ok, %{}, %{}}

  def submission(item) do
    with {:ok, record} <- get_record(item.session_id),
         {:ok, session} <- decode(record),
         true <- NativeSession.open?(session) do
      {:ok, %{"session_rev" => session.rev, "thread_rev" => session.thread.rev},
       %{jido_ai_session: NativeSession.encode(session)}}
    else
      _ -> {:error, :invalid_session}
    end
  end

  def publish(%{session_id: nil}, _result), do: :ok
  def publish(_item, %{status: status}) when status != :committed, do: :ok

  def publish(item, %{reply: %Jido.Signal{type: "jido.ai.response", data: reply}})
      when is_map(reply) do
    with {:ok, record} <- get_record(item.session_id),
         {:ok, session} <- decode(record),
         true <- NativeSession.open?(session),
         true <- session.rev == item.delivery["session_rev"],
         true <- session.thread.rev == item.delivery["thread_rev"],
         true <- field(reply, :request_id) == item.id,
         true <- field(reply, :session_id) == session.id,
         true <- field(reply, :thread_id) == session.thread.id,
         {:ok, entries} <- entries(field(reply, :session_entries), session.thread.rev),
         true <- field(reply, :thread_rev) == session.thread.rev + length(entries),
         true <- distinct_entries?(session, entries),
         next <- NativeSession.append(session, entries),
         {:ok, document} <- Jidoka.Runtime.Store.canonical(NativeSession.encode(next)),
         {:ok, _} <-
           Ash.update(
             record,
             %{
               document: document,
               revision: next.rev,
               last_message_at_ms: next.thread.updated_at
             },
             Keyword.put(@options, :action, :record_activity)
           )
           |> normalize() do
      :ok
    else
      {:error, :session_storage_error} = error -> error
      _ -> {:error, :invalid_session_result}
    end
  end

  def publish(_item, _result), do: {:error, :invalid_session_result}

  def messages(document) do
    with {:ok, session} <- NativeSession.decode(document) do
      entries = session.thread |> Thread.to_list() |> Enum.map(&Thread.Entry.encode/1)

      if Enum.any?(entries, &message?/1) do
        with {:ok, messages} <- ThreadCodec.message_delta(entries) do
          {:ok,
           messages
           |> Enum.reject(
             &(get_in(&1.payload, ["metadata", "jidoka", "visibility"]) == "internal")
           )
           |> Enum.with_index()
           |> Enum.map(fn {message, position} ->
             Map.merge(message, %{session_id: session.id, position: position})
           end)}
        end
      else
        {:ok, []}
      end
    end
  end

  defp message?(%{"kind" => %{"type" => "atom", "value" => "ai_message"}}), do: true
  defp message?(%{"kind" => "ai_message"}), do: true
  defp message?(_entry), do: false

  defp close(record, attrs) do
    with {:ok, saved} <-
           Ash.update(record, attrs, Keyword.put(@options, :action, :close)) |> normalize() do
      Store.load_public_session(saved)
    end
  end

  defp decode(%Session{document: document, id: id, revision: revision}) do
    case NativeSession.decode(document) do
      {:ok, %NativeSession{id: ^id, rev: ^revision} = session} -> {:ok, session}
      _ -> {:error, :invalid_session}
    end
  end

  defp entries(values, start) when is_list(values) and values != [] do
    values
    |> Enum.with_index(start)
    |> Enum.reduce_while({:ok, []}, fn {value, position}, {:ok, entries} ->
      case Thread.Entry.decode(value) do
        {:ok, %{seq: ^position} = entry} -> {:cont, {:ok, [entry | entries]}}
        _ -> {:halt, {:error, :invalid_session_result}}
      end
    end)
    |> case do
      {:ok, entries} -> {:ok, Enum.reverse(entries)}
      error -> error
    end
  end

  defp entries(_values, _start), do: {:error, :invalid_session_result}

  defp distinct_entries?(session, entries) do
    all = Thread.to_list(session.thread) ++ entries
    Enum.uniq_by(all, & &1.id) == all
  end

  defp field(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))

  defp normalize({:ok, _} = result), do: result
  defp normalize({:error, _}), do: {:error, :session_storage_error}
end
