defmodule Jidoka.Runtime.SessionTurnTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jido.Agent.Address
  alias Jido.AgentServer.TurnResult
  alias Jido.AI.Thread.Projection
  alias Jido.{Session, Signal}
  alias Jido.Thread.Entry
  alias Jidoka.Runtime.SessionTurn

  test "shapes an Action reply as user and assistant Session entries" do
    session = Session.new(id: "review")

    signal =
      Signal.new!("review.request", %{"input" => "Review this."}, id: "turn-1", source: "/test")

    reply = Signal.new!("review.response", %{output: "Looks good."}, source: "/test")

    assert {:ok, "Review this."} = SessionTurn.input(signal)
    assert SessionTurn.context(session, signal, :none) == %{}

    assert SessionTurn.context(session, signal, :full) == %{
             jidoka_session: Session.encode(session)
           }

    assert {:ok, next} = SessionTurn.append(session, signal, "Review this.", turn(signal, reply))

    assert [
             %Entry{
               payload: %{"role" => "user", "text" => "Review this."},
               refs: %{"turn_id" => "turn-1"}
             },
             %Entry{
               payload: %{"role" => "assistant", "text" => "Looks good."},
               refs: %{"turn_id" => "turn-1"}
             }
           ] = next.thread.entries

    invalid_reply = Signal.new!("review.response", %{output: 10}, source: "/test")

    assert {:error, :invalid_session_result} =
             SessionTurn.append(session, signal, "Review this.", turn(signal, invalid_reply))
  end

  test "saves the user text and assistant reply from a multimodal Chat Turn" do
    session = Session.new(id: "review")

    parts = [
      %{"type" => "text", "text" => "Review this."},
      %{"type" => "image", "data" => "bytes"}
    ]

    signal =
      Signal.new!("jido.ai.request", %{input: parts}, id: "reply_1", source: "/jidoka/chat")

    entries = [
      Entry.new(%{seq: 0, kind: :message, payload: %{"role" => "user", "content" => parts}}),
      Entry.new(%{
        seq: 1,
        kind: :message,
        payload: %{"role" => "assistant", "content" => "Reviewed."}
      })
    ]

    data = %{
      "request_id" => signal.id,
      "session_id" => session.id,
      "thread_id" => session.thread.id,
      "thread_rev" => 2,
      "session_entries" => Enum.map(entries, &Entry.encode/1)
    }

    assert {:ok, text} = SessionTurn.input(signal)
    assert text == "Review this."

    assert SessionTurn.context(session, signal, :none) == %{
             jido_ai_session: Session.encode(session)
           }

    reply = Signal.new!("jido.ai.response", data, source: "/test")

    assert {:ok, %Session{thread: %{rev: 2, entries: [user, assistant]}}} =
             SessionTurn.append(session, signal, text, turn(signal, reply))

    assert user.payload == %{"role" => "user", "content" => text}
    assert assistant == Enum.at(entries, 1)

    for {field, value} <- [
          {"request_id", "another-turn"},
          {"session_id", "another-session"},
          {"thread_id", "another-thread"},
          {"thread_rev", 5},
          {"session_entries", []},
          {"session_entries", Enum.reverse(data["session_entries"])}
        ] do
      invalid_reply =
        Signal.new!("jido.ai.response", Map.put(data, field, value), source: "/test")

      assert {:error, :invalid_session_result} =
               SessionTurn.append(session, signal, text, turn(signal, invalid_reply))
    end
  end

  test "a window skips unsuccessful runs and rejects an incomplete exchange" do
    signal =
      Signal.new!(
        "jido.ai.request",
        %{
          "input" => "Next",
          "context" => %{"max_messages" => 8, "max_bytes" => 8_192}
        },
        source: "/test"
      )

    opts = [max_session_bytes: 16_384]
    refs = %{run_id: "one"}
    {:ok, first} = Projection.append(Session.new(), %{role: :user, content: "Keep"}, refs)
    {:ok, first} = Projection.append(first, %{role: :assistant, content: "OK"}, refs)
    first = Projection.observe(first, :ai_request_outcome, %{status: :completed}, refs)

    for status <- [:failed, :blocked] do
      refs = %{run_id: "two"}
      {:ok, open} = Projection.append(first, %{role: :user, content: "Skip"}, refs)
      assert {:error, :invalid_context} = SessionTurn.for_submission(open, signal, opts)
      saved = Projection.observe(open, :ai_request_outcome, %{status: status}, refs)
      assert {:ok, projected} = SessionTurn.for_submission(saved, signal, opts)
      assert projected.thread.entries == first.thread.entries
    end
  end

  test "rejects missing and non-text input" do
    assert {:error, :invalid_session_input} = SessionTurn.input(nil)

    assert {:error, :invalid_session_input} =
             SessionTurn.input(Signal.new!("review.request", %{}, source: "/test"))

    assert {:error, :invalid_session_input} =
             SessionTurn.input(Signal.new!("review.request", %{input: 5}, source: "/test"))
  end

  defp turn(signal, reply) do
    %TurnResult{
      turn_id: signal.id,
      agent_address: Address.new!(namespace: "runtime", id: "reviewer"),
      agent_activation_id: "activation-1",
      status: :committed,
      durability: :durable,
      agent_revision: 1,
      persistence_revision: 1,
      reply: reply
    }
  end
end
