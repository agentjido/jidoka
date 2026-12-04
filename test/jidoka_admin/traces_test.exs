Code.require_file("unit_mocks_test.exs", __DIR__)

defmodule JidokaAdmin.TracesTest do
  use ExUnit.Case, async: true

  import Mimic

  alias Jidoka.{Accounts, Agents, Chat, Runtime}
  alias JidokaAdmin.Traces

  @moduletag :unit

  setup :verify_on_exit!

  test "limits recent Turns to 50 and retains the queue state and retry reason" do
    now = System.system_time(:millisecond)
    retry_at = now + 60_000

    rows = [
      %{work("delayed") | status: "pending", retry_after: retry_at, queued_at: now - 3_000},
      %{work("cancelled") | failure: "cancelled"},
      %{work("failed") | failure: "agent_not_found"},
      work("completed"),
      %{work("published") | status: "published"},
      %{work("running") | status: "prepared"},
      %{work("pending") | status: "pending", queued_at: now + 1_000}
      | for(index <- 8..51, do: work("turn-#{index}"))
    ]

    expect(Chat, :inspect_reply_work, fn {:agent_id, "agent"} -> {:ok, rows} end)
    expect(Chat, :turn_retry_reason, fn "delayed", ^retry_at -> "chat_turn_in_progress" end)

    assert {:ok, %{limited?: true, rows: visible}} = Traces.list({:agent_id, "agent"})
    assert length(visible) == 50
    assert List.last(visible).id == "turn-50"

    assert [
             %{
               id: "delayed",
               state: :delayed,
               reason: "chat_turn_in_progress",
               retry_at: ^retry_at
             },
             %{id: "cancelled", state: :cancelled, reason: "cancelled"},
             %{id: "failed", state: :failed, reason: "agent_not_found"},
             %{id: "completed", state: :completed},
             %{id: "published", state: :published},
             %{id: "running", state: :running},
             %{id: "pending", state: :pending, age_s: 0}
           ] = Enum.take(visible, 7)

    expect(Chat, :inspect_reply_work, fn :recent -> {:ok, Enum.take(rows, 50)} end)
    expect(Chat, :turn_retry_reason, fn "delayed", ^retry_at -> "chat_turn_in_progress" end)
    assert {:ok, %{limited?: false}} = Traces.list(:recent)
  end

  test "merges lifecycle events with the selected Turn's saved entries in order" do
    expect(Chat, :inspect_reply_work, fn {:id, "selected"} ->
      {:ok, [%{work("selected") | trigger_author: "system:scheduler"}]}
    end)

    expect(Chat, :turn_events, fn "selected" ->
      {:ok,
       [
         %{id: "finished", stage: "reply_published", at: 50, details: %{status: "ok"}},
         %{
           id: "request",
           stage: "model_request",
           at: 10,
           details: %{name: "provider:model", private: nil}
         },
         %{id: "prepared", stage: "prepared", at: 1, details: %{}}
       ]}
    end)

    reject(&Chat.reply_publication_time/1)

    expect(Runtime, :session_trace, fn "agent", "session" ->
      {:ok,
       %{
         agent_id: "agent",
         id: "session",
         entries: [
           entry("action", "ai_tool_attempt", 5, "selected"),
           entry("message", "ai_message", 3, "selected"),
           entry("model", "ai_model_attempt", 2, "selected"),
           entry("unrelated", "ai_message", 4, "other"),
           entry("outcome", "ai_request_outcome", 6, "selected")
         ]
       }}
    end)

    assert {:ok, %{session: %{entries: filtered}, events: events}} = Traces.turn("selected")
    assert Enum.map(filtered, & &1.id) == ~w(action message model outcome)

    assert Enum.map(events, &{&1.stage, &1.payload}) == [
             {:scheduled_prompt, {:chat_message, "selected", :submitted}},
             {"prepared", nil},
             {"model_request", {:model_request, "selected", "request"}},
             {"ai_model_attempt", {:model_summary, "agent", "session", "model"}},
             {"ai_message", {:ai_message, "agent", "session", "message"}},
             {"ai_tool_attempt", {:action, "agent", "session", "action"}},
             {"ai_request_outcome", nil},
             {"reply_published", {:chat_message, "selected", :published}}
           ]
  end

  test "uses the publication record and omits a Session without this Turn" do
    expect(Chat, :inspect_reply_work, fn {:id, "legacy"} -> {:ok, [work("legacy")]} end)
    expect(Chat, :turn_events, fn "legacy" -> {:ok, []} end)
    expect(Chat, :reply_publication_time, fn "legacy" -> 20 end)

    expect(Runtime, :session_trace, fn "agent", "session" ->
      {:ok, %{entries: [entry("message", "ai_message", 3, "other")]}}
    end)

    assert {:ok,
            %{
              session: nil,
              events: [
                %{stage: :trigger_recorded, payload: {:chat_message, "legacy", :submitted}},
                %{stage: :reply_published, at: 20, payload: {:chat_message, "legacy", :published}}
              ]
            }} = Traces.turn("legacy")
  end

  test "returns storage errors and finds each exact ID with the appropriate route" do
    expect(Chat, :inspect_reply_work, fn {:id, "missing"} -> {:error, :unavailable} end)
    assert Traces.turn("missing") == {:error, :unavailable}

    stub(Accounts, :owner, fn -> {:ok, %{id: "owner"}} end)
    ids = ["sample agent", "room/1", "session:1", "turn+1"]

    expect(Agents, :get, 4, fn
      "sample agent" -> {:ok, %{id: "sample agent"}}
      _id -> {:error, :agent_not_found}
    end)

    expect(Chat, :get_room, 4, fn
      {:human, "owner"}, "room/1" -> {:ok, %{id: "room/1"}}
      {:human, "owner"}, _id -> {:error, :room_not_found}
    end)

    expect(Runtime, :session_trace, 4, fn
      "session:1" -> {:ok, %{id: "session:1"}}
      _id -> {:error, :session_not_found}
    end)

    expect(Chat, :inspect_reply_work, 4, fn
      {:id, "turn+1"} -> {:ok, [work("turn+1")]}
      {:id, _id} -> {:ok, []}
    end)

    assert Enum.map(ids, &Traces.lookup/1) == [
             [%{kind: "Agent", path: "/admin/agents?agent=sample+agent"}],
             [%{kind: "Room", path: "/admin/chat?room=room%2F1"}],
             [%{kind: "Session", path: "/admin/traces?session=session%3A1"}],
             [%{kind: "Turn", path: "/admin/traces?turn=turn%2B1"}]
           ]
  end

  defp work(id) do
    %{
      id: id,
      status: "done",
      failure: nil,
      queued_at: 1,
      retry_after: 0,
      trigger_author: "human:owner",
      agent_id: "agent",
      session_id: "session"
    }
  end

  defp entry(id, kind, seq, turn_id) do
    %{
      id: id,
      kind: kind,
      at: 10,
      seq: seq,
      turn_id: turn_id,
      name: nil,
      status: "ok",
      duration_ms: nil,
      details: %{}
    }
  end
end
