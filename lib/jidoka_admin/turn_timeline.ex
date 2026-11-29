defmodule JidokaAdmin.TurnTimeline do
  @moduledoc false

  @live_stages ~w(model_started model_request model_finished action_started action_finished action_result)
  @saved_stages ~w(ai_model_attempt ai_tool_attempt ai_review)

  def rows(events, state) do
    order = events |> Enum.with_index() |> Map.new(fn {event, index} -> {event.id, index} end)
    live = events |> Enum.filter(&(&1.stage in @live_stages)) |> calls("model_started")

    saved =
      events
      |> Enum.filter(&saved_call_event?/1)
      |> Enum.sort_by(& &1.sequence)
      |> calls("ai_model_attempt")

    groups =
      saved
      |> join_calls(live)
      |> Enum.sort_by(fn [start | _] -> Map.fetch!(order, start.id) end)
      |> Enum.with_index(1)

    active_call = if state == :running, do: length(groups)

    {heads, members} =
      Enum.reduce(groups, {%{}, MapSet.new()}, fn {[start | _] = entries, number},
                                                  {heads, members} ->
        row = %{
          id: "call-" <> start.id,
          call: number,
          at: start.at,
          name: model_name(entries),
          active?: number == active_call,
          duration_ms: model_duration(entries),
          action_count: action_count(entries),
          members: Enum.sort_by(entries, &Map.fetch!(order, &1.id))
        }

        {Map.put(heads, start.id, row), Enum.reduce(entries, members, &MapSet.put(&2, &1.id))}
      end)

    Enum.flat_map(events, fn event ->
      case Map.fetch(heads, event.id) do
        {:ok, row} -> [row]
        :error -> if MapSet.member?(members, event.id), do: [], else: [event]
      end
    end)
  end

  defp saved_call_event?(event) do
    event.stage in @saved_stages or
      (event.stage == "ai_message" and event.name in ["assistant", "tool"])
  end

  defp calls(events, start_stage) do
    events
    |> Enum.reduce([], fn
      %{stage: ^start_stage} = entry, groups -> [[entry] | groups]
      entry, [current | groups] -> [[entry | current] | groups]
      _entry, [] -> []
    end)
    |> Enum.reverse()
    |> Enum.map(&Enum.reverse/1)
  end

  defp join_calls(saved, live) do
    {unmatched, matched} =
      Enum.reduce(saved, {live, []}, fn [attempt | _] = entries, {available, matched} ->
        case matching_live_call(available, attempt.details[:started_at_ms]) do
          nil ->
            {available, [entries | matched]}

          index ->
            {events, remaining} = List.pop_at(available, index)
            {remaining, [events ++ entries | matched]}
        end
      end)

    unmatched ++ matched
  end

  # Session entries arrive after execution. Compare the actual model start
  # inside the saved attempt with the live span, rather than its save time.
  defp matching_live_call(live, started_at) when is_integer(started_at) do
    matches =
      for {[start | entries], index} <- Enum.with_index(live),
          start.at <= started_at,
          stop <- [Enum.find(entries, &(&1.stage == "model_finished"))],
          is_nil(stop) or started_at <= stop.at do
        {started_at - start.at, index}
      end

    case Enum.min(matches, fn -> nil end) do
      {_distance, index} -> index
      nil -> nil
    end
  end

  defp matching_live_call(_live, _started_at), do: nil

  defp model_name(entries) do
    Enum.find_value(entries, fn entry ->
      if entry.stage in ["model_request", "ai_model_attempt"], do: entry.name
    end)
  end

  defp model_duration(entries) do
    Enum.find_value(entries, fn entry ->
      if entry.stage == "ai_model_attempt", do: entry.duration_ms
    end) ||
      Enum.find_value(entries, fn entry ->
        if entry.stage == "model_finished", do: entry.duration_ms
      end)
  end

  defp action_count(entries) do
    saved =
      for %{stage: "ai_tool_attempt"} = entry <- entries, do: entry.details[:call_id] || entry.id

    ids =
      case saved do
        [] ->
          Enum.flat_map(entries, fn
            %{stage: "action_started"} = entry ->
              [action_id(entry) || entry.id]

            %{stage: stage} = entry when stage in ["action_finished", "action_result"] ->
              List.wrap(action_id(entry))

            _entry ->
              []
          end)

        _attempts ->
          saved
      end

    ids |> MapSet.new() |> MapSet.size()
  end

  defp action_id(entry), do: entry.details[:call_id] || entry.details[:attempt_id]
end
