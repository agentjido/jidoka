defmodule Jidoka.Agents.Builder.Context do
  @moduledoc """
  Shortens the messages of one model call by rule.

  No model writes any part of the result, and the saved conversation is not
  changed. A shortened tool result keeps its call ID and says how to get
  the content again, so nothing is lost.

  1. A read that a later read of the same lines replaced, or that a later
     edit made stale, becomes a short note.
  2. When the messages are still over the budget, large tool results
     outside the most recent ones become notes, oldest first.
  """

  alias ReqLLM.Context

  @defaults %{soft_bytes: 120_000, keep_recent: 6, stub_over_bytes: 2_000}

  @type budget :: %{
          optional(:soft_bytes) => pos_integer(),
          optional(:keep_recent) => non_neg_integer(),
          optional(:stub_over_bytes) => pos_integer()
        }

  @doc "Returns the messages to send, given the messages of the conversation."
  @spec shape([map()], budget()) :: [map()]
  def shape(messages, budget \\ %{}) do
    budget = Map.merge(@defaults, budget)
    messages |> supersede() |> trim(budget)
  end

  # Walk from the newest message so that each read knows what came after it.
  defp supersede(messages) do
    {shaped, _seen} = messages |> Enum.reverse() |> Enum.map_reduce(%{}, &supersede/2)
    Enum.reverse(shaped)
  end

  defp supersede(%{role: :tool, name: name} = message, seen) when name in ["edit", "write"] do
    case output(message) do
      %{"path" => path} -> {message, Map.put(seen, path, :changed)}
      _failed -> {message, seen}
    end
  end

  defp supersede(%{role: :tool, name: "read"} = message, seen) do
    case output(message) do
      %{"path" => path, "content" => _content} = read ->
        lines = {path, read["start_line"]}

        cond do
          seen[path] == :changed ->
            {note(message, path, "This file changed after this read. Read it again."), seen}

          is_map_key(seen, lines) ->
            {note(message, path, "A later read of the same lines replaced this one."), seen}

          true ->
            {message, Map.put(seen, lines, :read)}
        end

      _other ->
        {message, seen}
    end
  end

  defp supersede(message, seen), do: {message, seen}

  defp trim(messages, budget) do
    over = bytes(messages) - budget.soft_bytes

    if over <= 0 do
      messages
    else
      tools = for {%{role: :tool}, index} <- Enum.with_index(messages), do: index
      kept = tools |> Enum.take(-budget.keep_recent) |> MapSet.new()

      {shaped, _over} =
        messages
        |> Enum.with_index()
        |> Enum.map_reduce(over, fn {message, index}, over ->
          set_aside(message, over, index in kept, budget)
        end)

      shaped
    end
  end

  # Replaces an old, large tool result with a note while the total is over.
  defp set_aside(%{role: :tool} = message, over, false, budget) when over > 0 do
    size = bytes([message])

    if size > budget.stub_over_bytes do
      note =
        note(message, nil, "Set aside to save space. Call #{message.name} again if you need it.")

      {note, over - size + bytes([note])}
    else
      {message, over}
    end
  end

  defp set_aside(message, over, _kept?, _budget), do: {message, over}

  @doc "Returns the size of the messages in bytes."
  @spec bytes([map()]) :: non_neg_integer()
  def bytes(messages), do: Enum.sum_by(messages, &size/1)

  defp size(%{role: :tool} = message), do: :erlang.external_size(output(message))

  defp size(%{content: parts}) when is_list(parts),
    do: Enum.sum_by(parts, &byte_size(Map.get(&1, :text) || ""))

  defp size(_message), do: 0

  defp output(%{metadata: %{tool_output: output}}), do: output
  defp output(_message), do: nil

  defp note(message, path, text) do
    output = if path, do: %{"path" => path, "omitted" => text}, else: %{"omitted" => text}

    Context.tool_result_message(
      message.name,
      message.tool_call_id,
      output,
      Map.take(message.metadata, [:jido])
    )
  end
end
