defmodule Jidoka.Chat.TurnEventsUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.{Chat, Storage}
  alias Jidoka.Chat.TurnEvents
  alias Phoenix.PubSub

  @moduletag :unit
  @turn "reply_review"

  test "persists allowed details and limits event notifications to the matching Turn and queue" do
    repo = Storage.repo()

    expect(repo, :insert_all, fn TurnEvents, [row], [log: false] ->
      assert row == %{
               turn_id: @turn,
               at: 5_000,
               stage: "retry_scheduled",
               details: %{"reason" => "provider_busy", "retry_at" => 7_000},
               payload: nil
             }

      send(self(), :written)
      {1, nil}
    end)

    expect(PubSub, :broadcast, fn Jidoka.PubSub,
                                  "chat:turn_trace:reply_review",
                                  {:chat_trace_changed, @turn, :retry_scheduled} ->
      assert_received :written
      :ok
    end)

    expect(PubSub, :broadcast, fn Jidoka.PubSub, "chat:turn_traces", :chat_trace_changed ->
      :ok
    end)

    details = %{
      reason: :provider_busy,
      retry_at: 7_000,
      input: "secret",
      request_id: String.duplicate("r", 256),
      effects: %{one: true}
    }

    assert :ok = Chat.record_turn_event(@turn, :retry_scheduled, details, nil, 5_000)
  end

  test "keeps stored payloads out of event listings and reads only a scoped model request" do
    repo = Storage.repo()

    event = %{
      id: 2,
      at: 2_000,
      stage: "model_request",
      details: %{"name" => "model", "private" => "hidden"}
    }

    expect(repo, :all, fn query ->
      assert query.from.source == {"jidoka_chat_turn_events", TurnEvents}
      assert [%{params: [{@turn, _type}]}] = query.wheres
      [event]
    end)

    assert {:ok, [%{id: 2, at: 2_000, stage: "model_request", details: %{name: "model"}} = view]} =
             Chat.turn_events(@turn)

    refute Map.has_key?(view, :payload)

    for {stored, result} <- [
          {~s({"messages":[]}), {:ok, %{"messages" => []}}},
          {nil, {:error, :trace_payload_not_found}}
        ] do
      expect(repo, :one, fn query, [log: false] ->
        assert query.from.source == {"jidoka_chat_turn_events", TurnEvents}
        assert [%{params: [{2, _}, {@turn, _}]}] = query.wheres
        stored
      end)

      assert Chat.turn_model_request(@turn, 2) == result
    end
  end

  test "uses distinct subscriptions for all traces and for one Turn" do
    for {target, topic} <- [
          {:recent, "chat:turn_traces"},
          {@turn, "chat:turn_trace:reply_review"}
        ] do
      expect(PubSub, :subscribe, fn Jidoka.PubSub, ^topic -> :ok end)
      expect(PubSub, :unsubscribe, fn Jidoka.PubSub, ^topic -> :ok end)

      assert :ok = Chat.subscribe_turn_events(target)
      assert :ok = Chat.unsubscribe_turn_events(target)
    end

    expect(PubSub, :subscribe, fn Jidoka.PubSub, "chat:reply_work" -> :ok end)
    assert :ok = Chat.subscribe_reply_work()
  end

  test "returns a retry reason only for the requested latest deadline" do
    repo = Storage.repo()

    expect(repo, :one, 2, fn query ->
      assert query.from.source == {"jidoka_chat_turn_events", TurnEvents}
      assert query.limit.expr == 1
      %{"retry_at" => 7_000, "reason" => "provider_busy"}
    end)

    assert Chat.turn_retry_reason(@turn, 7_000) == "provider_busy"
    assert Chat.turn_retry_reason(@turn, 6_000) == nil

    expect(repo, :one, fn _query -> raise DBConnection.ConnectionError, "private reason" end)
    assert Chat.turn_retry_reason(@turn, 7_000) == nil
  end
end
