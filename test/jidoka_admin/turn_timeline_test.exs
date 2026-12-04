defmodule JidokaAdmin.TurnTimelineTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias JidokaAdmin.TurnTimeline

  test "matches saved responses and Actions to the right live call when timestamps tie" do
    events = [
      event("trigger", :trigger_recorded, 0),
      event("start-1", "model_started", 10),
      event("request-1", "model_request", 10, name: "provider:model"),
      event("finish-1", "model_finished", 20, duration_ms: 10),
      event("start-2", "model_started", 20),
      event("request-2", "model_request", 20),
      event("saved-1", "ai_model_attempt", 20, sequence: 1, started_at: 11, duration_ms: 9),
      event("response-1", "ai_message", 20, sequence: 2, name: "assistant"),
      event("action-1", "ai_tool_attempt", 20, sequence: 3),
      event("tool-1", "ai_message", 20, sequence: 4, name: "tool"),
      event("finish-2", "model_finished", 30, duration_ms: 10),
      event("saved-2", "ai_model_attempt", 30, sequence: 5, started_at: 21),
      event("response-2", "ai_message", 30, sequence: 6, name: "assistant"),
      event("completed", "completed", 31)
    ]

    assert [
             %{id: "trigger"},
             %{
               id: "call-start-1",
               call: 1,
               name: "provider:model",
               duration_ms: 9,
               action_count: 1,
               active?: false,
               members: first
             },
             %{id: "call-start-2", call: 2, duration_ms: 10, action_count: 0, members: second},
             %{id: "completed"}
           ] = TurnTimeline.rows(events, :completed)

    assert ids(first) == ~w(start-1 request-1 finish-1 saved-1 response-1 action-1 tool-1)
    assert ids(second) == ~w(start-2 request-2 finish-2 saved-2 response-2)
  end

  test "keeps the current call active after the model responds while its Actions run" do
    events = [
      event("start", "model_started", 1),
      event("finish", "model_finished", 3, duration_ms: 2),
      event("action-1-start", "action_started", 4, call_id: "one"),
      event("action-2-start", "action_started", 5, call_id: "two"),
      event("action-1-finish", "action_finished", 6, call_id: "one")
    ]

    assert [%{active?: true, duration_ms: 2, action_count: 2}] =
             TurnTimeline.rows(events, :running)

    assert [%{active?: false}, %{active?: true, duration_ms: nil, action_count: 0}] =
             TurnTimeline.rows(events ++ [event("next-start", "model_started", 7)], :running)
  end

  test "joins interleaved model phases and saved attempts by ID" do
    events = [
      event("start-1", "model_started", 10, model_attempt_id: "one"),
      event("start-2", "model_started", 10, model_attempt_id: "two"),
      event("context-1", "model_context_ready", 10, model_attempt_id: "one"),
      event("provider-2", "model_provider_finished", 10, model_attempt_id: "two"),
      event("saved-2", "ai_model_attempt", 10,
        sequence: 1,
        started_at: 10,
        model_attempt_id: "two"
      ),
      event("saved-1", "ai_model_attempt", 10,
        sequence: 2,
        started_at: 10,
        model_attempt_id: "one"
      ),
      event("unmatched", "ai_model_attempt", 10,
        sequence: 3,
        started_at: 10,
        model_attempt_id: "three"
      ),
      event("link-receipt", "link_write", 10)
    ]

    assert [
             %{id: "call-start-1", members: first},
             %{id: "call-start-2", members: second},
             %{id: "call-unmatched"},
             %{id: "link-receipt"}
           ] = TurnTimeline.rows(events, :completed)

    assert ids(first) == ~w(start-1 context-1 saved-1)
    assert ids(second) == ~w(start-2 provider-2 saved-2)
  end

  test "groups older Turns from saved Session entries" do
    events = [
      event("user", "ai_message", 0, sequence: 0, name: "user"),
      event("attempt-1", "ai_model_attempt", 10, sequence: 1, name: "older:model"),
      event("response-1", "ai_message", 10, sequence: 2, name: "assistant"),
      event("action", "ai_tool_attempt", 20, sequence: 3),
      event("attempt-2", "ai_model_attempt", 30, sequence: 4, name: "older:model"),
      event("response-2", "ai_message", 30, sequence: 5, name: "assistant"),
      event("outcome", "ai_request_outcome", 31, sequence: 6)
    ]

    assert [
             %{id: "user"},
             %{id: "call-attempt-1", members: first},
             %{id: "call-attempt-2", members: second},
             %{id: "outcome"}
           ] = TurnTimeline.rows(events, :completed)

    assert ids(first) == ~w(attempt-1 response-1 action)
    assert ids(second) == ~w(attempt-2 response-2)
  end

  defp ids(events), do: Enum.map(events, & &1.id)

  defp event(id, stage, at, opts \\ []) do
    %{
      id: id,
      stage: stage,
      at: at,
      sequence: opts[:sequence],
      name: opts[:name],
      duration_ms: opts[:duration_ms],
      details: %{
        started_at_ms: opts[:started_at],
        call_id: opts[:call_id],
        model_attempt_id: opts[:model_attempt_id]
      }
    }
  end
end
