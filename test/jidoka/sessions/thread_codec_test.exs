defmodule Jidoka.Runtime.Sessions.ThreadCodecTest do
  use ExUnit.Case, async: true

  alias Jidoka.Runtime.Sessions.ThreadCodec

  test "shows only text content parts from current and durable messages" do
    parts = [
      %{type: :thinking, text: "private reasoning"},
      %{type: :text, text: "Answer"},
      %{type: :image, text: "not visible"},
      %{type: :text, text: "."}
    ]

    assert Jidoka.Runtime.Sessions.visible_text(%{content: parts}) == "Answer."

    assert Jidoka.Runtime.Sessions.visible_text(Jason.decode!(Jason.encode!(%{content: parts}))) ==
             "Answer."

    assert Jidoka.Runtime.Sessions.visible_text(%{"content" => "Legacy text"}) == "Legacy text"

    assert Jidoka.Runtime.Sessions.visible_text(%{content: [%{type: :thinking, text: "private"}]}) ==
             ""
  end

  test "rebuilds one portable session and groups messages by run" do
    inserted_at = ~U[2026-01-02 03:04:05.678Z]

    stored = %{
      id: "session_codec",
      inserted_at: inserted_at,
      metadata: %{"source" => "test"},
      messages: [
        stored_message("user-1", :user, "Question", "request-1", "run-1", 10),
        stored_message("assistant-1", :assistant, "Answer", "request-1", "run-1", 11)
      ]
    }

    session = ThreadCodec.to_session(stored)

    assert session.id == "session_codec"
    assert session.created_at == DateTime.to_unix(inserted_at, :millisecond)
    assert session.metadata == %{"source" => "test"}

    assert [user, assistant, outcome] = session.thread.entries
    assert {user.id, user.kind, user.seq} == {"user-1", :ai_message, 0}
    assert {assistant.id, assistant.kind, assistant.seq} == {"assistant-1", :ai_message, 1}
    assert outcome.kind == :ai_request_outcome
    assert outcome.payload == %{"status" => "completed"}
    assert outcome.refs == %{request_id: "request-1", run_id: "run-1"}
  end

  test "uses a UTC millisecond value for a naive inserted time" do
    inserted_at = ~N[2026-02-03 04:05:06.007]

    session =
      ThreadCodec.to_session(%{
        id: "session_naive",
        inserted_at: inserted_at,
        metadata: %{},
        messages: []
      })

    expected = inserted_at |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix(:millisecond)
    assert session.created_at == expected
    assert session.thread.entries == []
  end

  test "decodes message entries and applies the outcome for each run" do
    entries = [
      entry(
        :ai_message,
        %{role: :user, content: "Question"},
        %{request_id: "r1", run_id: "run1"},
        1
      ),
      entry(
        "ai_message",
        %{"role" => "assistant", "content" => "Answer"},
        %{"request_id" => "r1", "run_id" => "run1"},
        2
      ),
      entry(:ai_request_outcome, %{status: :blocked}, %{run_id: "run1"}, 3)
    ]

    assert {:ok, [user, assistant]} = ThreadCodec.message_delta(entries)
    assert user.role == :user
    assert assistant.role == :assistant
    assert Enum.all?([user, assistant], &(&1.status == :blocked))
    assert user.refs == %{"request_id" => "r1", "run_id" => "run1"}
  end

  test "rejects malformed deltas and incomplete message contracts" do
    valid_message =
      entry(:ai_message, %{role: :user}, %{request_id: "request", run_id: "run"}, 1)

    assert {:error, :invalid_session_entries} = ThreadCodec.message_delta(:not_a_list)
    assert {:error, :invalid_session_entries} = ThreadCodec.message_delta([%{"bad" => true}])
    assert {:error, :invalid_session_entries} = ThreadCodec.message_delta([])
    assert {:error, :invalid_session_entries} = ThreadCodec.message_delta([valid_message])

    assert {:error, :invalid_session_entries} =
             ThreadCodec.message_delta([
               entry(:ai_message, %{role: :unknown}, %{request_id: "request", run_id: "run"}, 1),
               entry(:ai_request_outcome, %{status: :completed}, %{run_id: "run"}, 2)
             ])

    assert {:error, :invalid_session_entries} =
             ThreadCodec.message_delta([
               valid_message,
               entry(:ai_request_outcome, %{status: :unknown}, %{run_id: "run"}, 2)
             ])
  end

  defp stored_message(id, role, content, request_id, run_id, at) do
    %{
      id: id,
      role: role,
      payload: %{"role" => Atom.to_string(role), "content" => content},
      refs: %{"request_id" => request_id, "run_id" => run_id},
      request_id: request_id,
      run_id: run_id,
      status: :completed,
      occurred_at_ms: at
    }
  end

  defp entry(kind, payload, refs, at) do
    Jido.Thread.Entry.new(
      id: "entry-#{System.unique_integer([:positive])}",
      kind: kind,
      payload: payload,
      refs: refs,
      at: at
    )
  end
end
