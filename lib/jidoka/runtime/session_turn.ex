defmodule Jidoka.Runtime.SessionTurn do
  @moduledoc false

  alias Jido.{Session, Signal}
  alias Jido.AgentServer.TurnResult
  alias Jido.AI.Thread.Projection
  alias Jido.Thread.Entry

  @ai_request "jido.ai.request"
  @ai_response "jido.ai.response"

  @doc "Reads the user input for the Turn."
  def input(%Signal{
        id: id,
        type: @ai_request,
        source: "/jidoka/chat",
        data: %{input: [%{"type" => "text", "text" => text} | _parts]}
      })
      when is_binary(id) and id != "" and is_binary(text),
      do: {:ok, text}

  def input(%Signal{id: id, type: @ai_request, data: data})
      when is_binary(id) and id != "" and is_map(data) do
    case field(data, :input) do
      parts when is_list(parts) and parts != [] ->
        with true <- Enum.all?(parts, &text_part?/1) do
          {:ok, Enum.map_join(parts, "\n", &field(&1, :text))}
        else
          false -> {:error, :invalid_session_input}
        end

      text when is_binary(text) ->
        {:ok, text}

      _invalid ->
        {:error, :invalid_session_input}
    end
  end

  def input(%Signal{id: id, data: data}) when is_binary(id) and id != "" and is_map(data) do
    case field(data, :input) do
      input when is_binary(input) -> {:ok, input}
      _invalid -> {:error, :invalid_session_input}
    end
  end

  def input(_signal), do: {:error, :invalid_session_input}

  @doc "Selects the history to submit after checking the full saved Session."
  def for_submission(session, signal, opts) do
    case Keyword.fetch(opts, :max_session_bytes) do
      :error -> {:ok, session}
      {:ok, limit} -> window(session, signal, limit)
    end
  end

  defp window(session, %Signal{type: @ai_request, data: data}, limit)
       when is_integer(limit) and limit > 0 do
    with context when is_map(context) <- field(data, :context),
         count when is_integer(count) and count in 1..512 <- field(context, :max_messages),
         bytes when is_integer(bytes) and bytes in 1_024..2_000_000 <- field(context, :max_bytes) do
      # SessionStore has already checked this caller's transcript. Only decode
      # the newest batches needed by Jido. Each batch must be in append order.
      session.thread.entries
      |> Enum.reverse()
      |> Stream.chunk_by(&field(&1.refs, :run_id))
      |> Stream.reject(&unsuccessful?/1)
      |> Stream.map(&Enum.reverse/1)
      |> Projection.window(%{
        session_id: session.id,
        max_messages: count,
        max_bytes: bytes,
        max_session_bytes: limit
      })
    else
      _invalid -> {:error, :invalid_window}
    end
  end

  defp window(_session, _signal, _limit), do: {:error, :invalid_window}

  defp unsuccessful?([%Entry{kind: kind, payload: payload} | _])
       when kind in [:ai_request_outcome, "ai_request_outcome"],
       do: field(payload, :status) in [:failed, "failed", :blocked, "blocked"]

  defp unsuccessful?(_batch), do: false

  @doc "Builds the inference context for the Turn."
  def context(session, %Signal{type: @ai_request}, _action_history),
    do: %{jido_ai_session: Session.encode(session)}

  def context(_session, %Signal{}, :none), do: %{}

  def context(session, %Signal{}, :full), do: %{jidoka_session: Session.encode(session)}

  @doc "Checks the reply against the submitted Thread and appends to the full Session."
  def append(session, signal, input, turn), do: append(session, signal, input, turn, session)

  def append(
        session,
        %Signal{id: id, type: @ai_request} = signal,
        input,
        %TurnResult{
          turn_id: id,
          reply: %Signal{type: @ai_response, data: data}
        },
        submitted
      )
      when is_map(data) do
    with true <- field(data, :request_id) == id,
         true <- field(data, :session_id) == session.id,
         true <- field(data, :thread_id) == submitted.thread.id,
         {:ok, entries} <- decode_entries(field(data, :session_entries), submitted.thread.rev),
         true <- field(data, :thread_rev) == submitted.thread.rev + length(entries) do
      {:ok, Session.append(session, saved_entries(entries, signal, input))}
    else
      _invalid -> {:error, :invalid_session_result}
    end
  end

  def append(
        session,
        %Signal{id: id, type: type},
        input,
        %TurnResult{
          turn_id: id,
          reply: %Signal{data: data}
        },
        _submitted
      )
      when type != @ai_request and is_map(data) do
    case field(data, :output) do
      output when is_binary(output) ->
        entries = [
          message("user", input, id),
          message("assistant", output, id)
        ]

        {:ok, Session.append(session, entries)}

      _invalid ->
        {:error, :invalid_session_result}
    end
  end

  def append(_session, _signal, _input, _turn, _submitted), do: {:error, :invalid_session_result}

  # The room retains the attachment. Save only the request context in the Session.
  defp saved_entries(entries, %Signal{source: "/jidoka/chat", data: %{input: parts}}, text)
       when is_list(parts) do
    Enum.map(entries, fn
      %Entry{payload: %{"role" => "user", "content" => _} = payload} = entry ->
        %{entry | payload: Map.put(payload, "content", text)}

      entry ->
        entry
    end)
  end

  defp saved_entries(entries, _signal, _input), do: entries

  defp message(role, text, turn_id) do
    %{kind: :message, payload: %{"role" => role, "text" => text}, refs: %{"turn_id" => turn_id}}
  end

  defp decode_entries(values, start) when is_list(values) and values != [] do
    values
    |> Enum.with_index(start)
    |> Enum.reduce_while({:ok, []}, fn {value, seq}, {:ok, entries} ->
      case Entry.decode(value) do
        {:ok, %Entry{seq: ^seq} = entry} -> {:cont, {:ok, [entry | entries]}}
        _invalid -> {:halt, {:error, :invalid_session_result}}
      end
    end)
    |> case do
      {:ok, entries} -> {:ok, Enum.reverse(entries)}
      {:error, _reason} = error -> error
    end
  end

  defp decode_entries(_values, _start), do: {:error, :invalid_session_result}

  defp text_part?(part) when is_map(part),
    do: field(part, :type) in [:text, "text"] and is_binary(field(part, :text))

  defp text_part?(_part), do: false

  defp field(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))
end
