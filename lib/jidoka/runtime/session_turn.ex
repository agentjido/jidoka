defmodule Jidoka.Runtime.SessionTurn do
  @moduledoc false

  alias Jido.{Session, Signal}
  alias Jido.AgentServer.TurnResult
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

  @doc "Builds the inference context for the Turn."
  def context(session, %Signal{type: @ai_request}, _action_history),
    do: %{jido_ai_session: Session.encode(session)}

  def context(_session, %Signal{}, :none), do: %{}

  def context(session, %Signal{}, :full), do: %{jidoka_session: Session.encode(session)}

  @doc "Adds a message to the Turn context."
  def append(session, %Signal{id: id, type: @ai_request} = signal, input, %TurnResult{
        turn_id: id,
        reply: %Signal{type: @ai_response, data: data}
      })
      when is_map(data) do
    with true <- field(data, :request_id) == id,
         true <- field(data, :session_id) == session.id,
         true <- field(data, :thread_id) == session.thread.id,
         {:ok, entries} <- decode_entries(field(data, :session_entries), session.thread.rev),
         true <- field(data, :thread_rev) == session.thread.rev + length(entries) do
      {:ok, Session.append(session, saved_entries(entries, signal, input))}
    else
      _invalid -> {:error, :invalid_session_result}
    end
  end

  def append(session, %Signal{id: id, type: type}, input, %TurnResult{
        turn_id: id,
        reply: %Signal{data: data}
      })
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

  def append(_session, _signal, _input, _turn), do: {:error, :invalid_session_result}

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
