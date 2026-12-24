defmodule JidokaAdmin.Traces do
  @moduledoc false

  alias Jidoka.{Accounts, Agents, Chat, Runtime}

  @limit 50

  @doc "Lists recent Chat Turn traces that match the filter."
  def list(filter) do
    with {:ok, rows} <- Chat.inspect_reply_work(filter) do
      {visible, rest} = Enum.split(rows, @limit)
      {:ok, %{rows: Enum.map(visible, &with_status/1), limited?: rest != []}}
    end
  end

  @doc "Loads a Chat Turn trace and its recorded events."
  def turn(id) do
    with {:ok, %{rows: [work]}} <- list({:id, id}),
         {:ok, recorded} <- Chat.turn_events(id) do
      trace =
        turn_session(work, id)

      lifecycle = history(work, recorded)
      events = Enum.sort_by(lifecycle ++ session_events(trace), &{&1.at || 0, &1.sequence || 0})

      {:ok, %{work: work, session: trace, events: events}}
    else
      {:ok, _empty} -> {:error, :turn_not_found}
      {:error, _reason} = error -> error
    end
  end

  @doc "Loads the runtime trace for a Session."
  def session(id), do: Runtime.session_trace(id)

  @doc "Converts Session trace entries to Admin timeline events."
  def session_events(nil), do: []

  def session_events(trace) do
    Enum.map(trace.entries, fn entry ->
      %{
        id: "entry-" <> entry.id,
        at: entry.at,
        sequence: entry.seq,
        turn_id: entry.turn_id,
        stage: entry.kind,
        name: entry.name,
        status: entry.status,
        duration_ms: entry.duration_ms,
        source:
          if(String.starts_with?(trace.id, "headless_"),
            do: "Headless Session",
            else: "Saved Session"
          ),
        details: entry.details,
        payload: session_payload(trace, entry)
      }
    end)
  end

  defp session_payload(trace, entry) do
    case entry.kind do
      "ai_message" -> {:ai_message, trace.agent_id, trace.id, entry.id}
      "ai_model_attempt" -> {:model_summary, trace.agent_id, trace.id, entry.id}
      "ai_tool_attempt" -> {:action, trace.agent_id, trace.id, entry.id}
      _other -> nil
    end
  end

  @doc "Finds Admin pages for an Agent, instance, Room, Turn, or Session ID."
  def lookup(id) do
    [
      lookup_agent(id),
      {lookup_room(id), "Room", path(:chat, room: id)},
      {session(id), "Session", path(:traces, session: id)},
      {lookup_turn(id), "Turn", path(:traces, turn: id)}
    ]
    |> Enum.flat_map(fn
      {{:ok, item}, kind, url} when not is_nil(item) -> [%{kind: kind, path: url}]
      _other -> []
    end)
  end

  @doc "Builds an Admin path with the supplied query parameters."
  def path(page, query \\ []) do
    path = "/admin/#{page}"
    query = Enum.reject(query, fn {_key, value} -> is_nil(value) or value == "" end)
    if query == [], do: path, else: path <> "?" <> URI.encode_query(query)
  end

  @doc "Routes an Agent or instance to its inspection page."
  def agent_path("instance:" <> _ = id), do: path(:runtime, instance: id)
  def agent_path(id), do: path(:agents, agent: id)

  defp lookup_agent("instance:" <> _ = id),
    do: {Runtime.get_agent_instance(id), "Instance", agent_path(id)}

  defp lookup_agent(id), do: {Agents.get(id), "Agent", agent_path(id)}

  defp lookup_room(id) do
    with {:ok, %{id: owner}} <- Accounts.owner(), do: Chat.get_room({:human, owner}, id)
  end

  defp lookup_turn(id) do
    case list({:id, id}) do
      {:ok, %{rows: [work]}} -> {:ok, work}
      _other -> {:error, :not_found}
    end
  end

  defp turn_session(work, id) do
    case Runtime.session_trace(work.agent_id, work.session_id) do
      {:ok, session} ->
        entries = Enum.filter(session.entries, &(&1.turn_id == id))
        if entries == [], do: nil, else: %{session | entries: entries}

      {:error, _reason} ->
        nil
    end
  end

  defp with_status(work) do
    now = Elixir.System.system_time(:millisecond)
    active? = work.status in ["pending", "prepared", "published"]
    retry_at = if active? and work.retry_after > now, do: work.retry_after

    state =
      work_state(work, retry_at)

    reason = work.failure || (retry_at && Chat.turn_retry_reason(work.id, retry_at))

    Map.merge(work, %{
      state: state,
      reason: reason,
      retry_at: retry_at,
      age_s: if(is_integer(work.queued_at), do: max(div(now - work.queued_at, 1_000), 0))
    })
  end

  defp work_state(work, retry_at) do
    cond do
      work.failure == "cancelled" -> :cancelled
      is_binary(work.failure) -> :failed
      is_integer(retry_at) -> :delayed
      work.status == "done" -> :completed
      work.status == "published" -> :published
      work.status == "prepared" -> :running
      true -> :pending
    end
  end

  defp history(work, recorded) do
    trigger =
      if work.trigger_author == "system:scheduler", do: :scheduled_prompt, else: :trigger_recorded

    queued =
      lifecycle("trigger", work.queued_at, trigger, "Chat record")
      |> Map.put(:payload, {:chat_message, work.id, :submitted})

    published =
      with false <- Enum.any?(recorded, &(&1.stage == "reply_published")),
           at when is_integer(at) <- Chat.reply_publication_time(work.id) do
        [
          lifecycle("reply", at, :reply_published, "Chat record")
          |> Map.put(:payload, {:chat_message, work.id, :published})
        ]
      else
        _other -> []
      end

    runtime =
      for event <- recorded do
        {summary, details} = Map.split(event.details, [:status, :name, :duration_ms])

        lifecycle("event-#{event.id}", event.at, event.stage, "Saved Turn")
        |> Map.merge(summary)
        |> Map.put(:details, details)
        |> Map.put(:payload, recorded_payload(event, work.id))
      end

    [queued | published] ++ runtime
  end

  defp recorded_payload(%{stage: "reply_published"}, turn), do: {:chat_message, turn, :published}
  defp recorded_payload(%{stage: "model_request", id: id}, turn), do: {:model_request, turn, id}
  defp recorded_payload(_event, _turn), do: nil

  defp lifecycle(id, at, stage, source) do
    %{
      id: id,
      at: at,
      sequence: nil,
      turn_id: nil,
      stage: stage,
      name: nil,
      status: nil,
      duration_ms: nil,
      source: source,
      details: %{},
      payload: nil
    }
  end
end
