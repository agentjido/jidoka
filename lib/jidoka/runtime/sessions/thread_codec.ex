defmodule Jidoka.Runtime.Sessions.ThreadCodec do
  @moduledoc "Converts durable Session messages to and from portable Jido thread entries."

  @doc "Returns visible text without reasoning or other non-text content parts."
  @spec visible_text(term()) :: String.t()
  def visible_text(payload) when is_map(payload), do: visible_text(field(payload, :content))
  def visible_text(content) when is_binary(content), do: content

  def visible_text(parts) when is_list(parts) do
    Enum.map_join(parts, fn part ->
      if field(part, :type) in [:text, "text"] and is_binary(field(part, :text)),
        do: field(part, :text),
        else: ""
    end)
  end

  def visible_text(_content), do: ""

  @spec to_session(map()) :: Jido.Session.t()
  def to_session(session) when is_map(session) do
    now = datetime_ms(session.inserted_at)
    thread = Jido.Thread.new(id: "#{session.id}:thread", now: now)

    thread =
      session.messages
      |> Enum.chunk_by(fn message -> message.run_id || {:message, message.id} end)
      |> Enum.reduce(thread, fn messages, current ->
        Jido.Thread.append(current, group_entries(messages))
      end)

    Jido.Session.from_thread(thread,
      id: session.id,
      created_at: now,
      metadata: session.metadata
    )
  end

  @spec message_delta([map()], keyword()) :: {:ok, [map()]} | {:error, :invalid_session_entries}
  def message_delta(encoded_entries, opts \\ [])

  def message_delta(encoded_entries, opts) when is_list(encoded_entries) and is_list(opts) do
    with {:ok, entries} <- decode_entries(encoded_entries),
         outcomes = request_outcomes(entries),
         messages = Enum.filter(entries, &(&1.kind in [:ai_message, "ai_message"])),
         true <- messages != [] do
      messages
      |> Enum.reduce_while({:ok, []}, fn entry, {:ok, values} ->
        case message_value(entry, outcomes) do
          {:ok, value} -> {:cont, {:ok, [value | values]}}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      end)
      |> case do
        {:ok, values} -> {:ok, values |> Enum.reverse() |> mark_input_visibility(opts)}
        {:error, _reason} = error -> error
      end
    else
      _other -> {:error, :invalid_session_entries}
    end
  end

  def message_delta(_entries, _opts), do: {:error, :invalid_session_entries}

  defp mark_input_visibility(messages, opts) do
    case Keyword.get(opts, :input_visibility, :visible) do
      :visible -> messages
      :internal -> Enum.map(messages, &mark_internal_user_message/1)
      _visibility -> messages
    end
  end

  defp mark_internal_user_message(%{role: :user, payload: payload} = message) do
    metadata = field(payload, :metadata)
    metadata = if is_map(metadata), do: metadata, else: %{}
    jidoka = field(metadata, :jidoka)
    jidoka = if is_map(jidoka), do: jidoka, else: %{}

    metadata =
      metadata
      |> Map.delete(:jidoka)
      |> Map.put("jidoka", Map.put(jidoka, "visibility", "internal"))

    payload = payload |> Map.delete(:metadata) |> Map.put("metadata", metadata)

    %{message | payload: payload}
  end

  defp mark_internal_user_message(message), do: message

  defp group_entries(messages) do
    entries =
      Enum.map(messages, fn message ->
        Jido.Thread.Entry.new(
          id: message.id,
          kind: :ai_message,
          payload: message.payload,
          refs: message.refs,
          at: message.occurred_at_ms
        )
      end)

    case List.last(messages) do
      %{run_id: run_id, request_id: request_id, status: status, occurred_at_ms: at}
      when is_binary(run_id) ->
        entries ++
          [
            Jido.Thread.Entry.new(
              id: "outcome:#{run_id}",
              kind: :ai_request_outcome,
              payload: %{"status" => Atom.to_string(status)},
              refs: %{request_id: request_id, run_id: run_id},
              at: at
            )
          ]

      _message ->
        entries
    end
  end

  defp decode_entries(entries) do
    Enum.reduce_while(entries, {:ok, []}, fn entry, {:ok, decoded} ->
      case Jido.Thread.Entry.decode(entry) do
        {:ok, value} -> {:cont, {:ok, [value | decoded]}}
        {:error, _reason} -> {:halt, {:error, :invalid_session_entries}}
      end
    end)
    |> case do
      {:ok, values} -> {:ok, Enum.reverse(values)}
      {:error, _reason} = error -> error
    end
  end

  defp request_outcomes(entries) do
    entries
    |> Enum.filter(&(&1.kind in [:ai_request_outcome, "ai_request_outcome"]))
    |> Map.new(fn entry ->
      {field(entry.refs, :run_id), status(field(entry.payload, :status))}
    end)
  end

  defp message_value(entry, outcomes) do
    id = entry.id
    payload = entry.payload
    refs = entry.refs
    request_id = field(refs, :request_id)
    run_id = field(refs, :run_id)
    role = role(field(payload, :role))

    with true <- is_binary(id) and id != "",
         true <- is_map(payload) and is_map(refs),
         true <- is_binary(request_id) and request_id != "",
         true <- is_binary(run_id) and run_id != "",
         true <- is_integer(entry.at) and entry.at >= 0,
         status when status in [:completed, :blocked, :failed] <- Map.get(outcomes, run_id),
         role when role in [:system, :user, :assistant, :tool] <- role do
      {:ok,
       %{
         id: id,
         role: role,
         payload: payload,
         refs: json_map(refs),
         request_id: request_id,
         run_id: run_id,
         status: status,
         occurred_at_ms: entry.at
       }}
    else
      _other -> {:error, :invalid_session_entries}
    end
  end

  defp datetime_ms(%DateTime{} = datetime), do: DateTime.to_unix(datetime, :millisecond)

  defp datetime_ms(%NaiveDateTime{} = datetime),
    do: datetime |> DateTime.from_naive!("Etc/UTC") |> datetime_ms()

  defp datetime_ms(_datetime), do: System.system_time(:millisecond)

  defp role(role) when role in [:system, :user, :assistant, :tool], do: role

  defp role(role) when role in ["system", "user", "assistant", "tool"],
    do: String.to_existing_atom(role)

  defp role(_role), do: nil

  defp status(status) when status in [:completed, :blocked, :failed], do: status

  defp status(status) when status in ["completed", "blocked", "failed"],
    do: String.to_existing_atom(status)

  defp status(_status), do: nil

  defp field(map, key) when is_map(map),
    do: Map.get(map, key, Map.get(map, Atom.to_string(key)))

  defp field(_value, _key), do: nil

  defp json_map(value) do
    value
    |> Jason.encode!()
    |> Jason.decode!()
  end
end
