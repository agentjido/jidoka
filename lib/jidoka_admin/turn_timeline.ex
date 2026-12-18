defmodule JidokaAdmin.TurnTimeline do
  @moduledoc false

  @live_stages ~w(model_started model_context_ready model_request model_snapshot_finished
                  model_provider_started model_provider_finished model_finished action_started
                  action_finished action_result)
  @saved_stages ~w(ai_model_attempt ai_tool_attempt ai_review)

  @doc "Builds the timeline rows and tracks calls that are still active."
  def rows(events, state) do
    order = events |> Enum.with_index() |> Map.new(fn {event, index} -> {event.id, index} end)
    live = live_calls(events)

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
      cond do
        Map.has_key?(heads, event.id) -> [Map.fetch!(heads, event.id)]
        MapSet.member?(members, event.id) -> []
        true -> [event]
      end
    end)
  end

  defp saved_call_event?(event) do
    event.stage in @saved_stages or
      (event.stage == "ai_message" and event.name in ["assistant", "tool"])
  end

  defp live_calls(events) do
    {_current, groups} =
      Enum.reduce(events, {nil, %{}}, fn
        %{stage: "model_started"} = entry, {_current, groups} ->
          key = entry.details[:model_attempt_id] || entry.id
          {key, Map.put(groups, key, [entry])}

        event, {current, groups} ->
          key = event.details[:model_attempt_id] || current

          if live_call_event?(event) and Map.has_key?(groups, key),
            do: {current, Map.update!(groups, key, &[event | &1])},
            else: {current, groups}
      end)

    for %{stage: "model_started"} = entry <- events do
      groups |> Map.fetch!(entry.details[:model_attempt_id] || entry.id) |> Enum.reverse()
    end
  end

  defp live_call_event?(%{stage: "link_write", details: %{call_id: id}}), do: is_binary(id)
  defp live_call_event?(event), do: event.stage in @live_stages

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
        case matching_live_call(available, attempt.details) do
          nil ->
            {available, [entries | matched]}

          index ->
            {events, remaining} = List.pop_at(available, index)
            {remaining, [events ++ entries | matched]}
        end
      end)

    unmatched ++ matched
  end

  defp matching_live_call(live, %{model_attempt_id: id}) when is_binary(id) do
    Enum.find_index(live, fn [start | _entries] -> start.details[:model_attempt_id] == id end)
  end

  # Keep timestamp matching for records from before Core supplied the attempt ID.
  defp matching_live_call(live, %{started_at_ms: started_at}) when is_integer(started_at) do
    matches =
      for {[start | entries], index} <- Enum.with_index(live),
          is_nil(start.details[:model_attempt_id]),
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
      if entry.stage in ["model_started", "model_request", "ai_model_attempt"], do: entry.name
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
