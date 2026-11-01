defmodule Jidoka.SessionsTest do
  use Jidoka.StorageCase, async: false

  alias Jido.AI.Thread.Projection
  alias Jidoka.Sessions.Store

  setup do
    :ok = Jidoka.Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Jidoka.Runtime.reconcile([])
    end)

    :ok
  end

  test "creates, lists, and gets durable Sessions" do
    agent_id = unique_id("session-list")
    assert {:ok, _agent} = Jidoka.create_agent(ai_agent_document(agent_id))

    assert {:ok, first} = Jidoka.create_session(agent_id)
    assert first.agent_id == agent_id
    assert first.agent_stream_version == 1
    assert first.agent_definition_version == 1
    assert first.title == "New conversation"
    assert first.status == :open
    assert is_nil(first.closed_at)
    assert first.messages == []

    assert {:ok, second} = Jidoka.create_session(agent_id, title: "Second conversation")
    assert second.id != first.id

    assert {:ok, sessions} = Jidoka.list_sessions(agent_id)
    assert MapSet.new(sessions, & &1.id) == MapSet.new([first.id, second.id])

    assert {:ok, selected} = Jidoka.get_session(second.id)
    assert selected.title == "Second conversation"
    assert selected.status == :open

    assert {:ok, closed} = Jidoka.close_session(second.id)
    assert closed.status == :closed
    assert %DateTime{} = closed.closed_at
  end

  test "validates Session creation against the Agent and accepted options" do
    agent_id = unique_id("session-options")
    assert {:ok, _agent} = Jidoka.create_agent(ai_agent_document(agent_id))

    assert {:ok, session} =
             Jidoka.create_session(agent_id, %{
               "title" => "Selected conversation",
               "metadata" => %{"source" => "test"}
             })

    assert session.title == "Selected conversation"
    assert session.metadata == %{"source" => "test"}
    assert {:error, :invalid_session} = Jidoka.create_session(agent_id, unknown: true)

    for attrs <- [
          %{title: nil},
          %{title: ""},
          %{title: 123},
          %{title: String.duplicate("a", 201)},
          %{metadata: nil},
          %{metadata: []},
          %{metadata: self()}
        ] do
      assert {:error, :invalid_session} = Jidoka.create_session(agent_id, attrs)
    end

    assert {:ok, [summary]} = Jidoka.list_session_summaries(agent_id)
    assert summary.id == session.id
    refute Map.has_key?(summary, :messages)

    assert {:error, :invalid_session_options} =
             Jidoka.list_session_summaries(agent_id, limit: 0)

    non_ai_id = unique_id("session-non-ai")

    assert {:ok, _agent} =
             Jidoka.create_agent(JidokaTest.AgentDocuments.greeter(non_ai_id, "Greeter"))

    assert {:error, :agent_has_no_ai_session} = Jidoka.create_session(non_ai_id)
    assert {:error, :agent_not_found} = Jidoka.Sessions.create("missing")
    assert {:error, :invalid_session} = Jidoka.Sessions.create("missing", :invalid)
  end

  test "stores ordered Messages from one Jido AI entry delta idempotently" do
    agent_id = unique_id("session-messages")
    assert {:ok, _agent} = Jidoka.create_agent(ai_agent_document(agent_id))
    assert {:ok, stored_session} = Jidoka.create_session(agent_id)

    entries =
      completed_entries(stored_session.id, "Explain durable sessions.", "They use messages.")

    assert {:ok, appended} = Store.append(stored_session.id, entries)
    assert appended.title == "Explain durable sessions."
    assert Enum.map(appended.messages, & &1.role) == [:user, :assistant]
    assert Enum.map(appended.messages, & &1.position) == [0, 1]
    assert Enum.all?(appended.messages, &(&1.status == :completed))

    assert Enum.map(appended.messages, & &1.payload["content"]) == [
             "Explain durable sessions.",
             "They use messages."
           ]

    assert {:ok, repeated} = Store.append(stored_session.id, entries)
    assert Enum.map(repeated.messages, & &1.id) == Enum.map(appended.messages, & &1.id)
    assert repeated.updated_at == appended.updated_at

    assert {:ok, fetched} = Jidoka.get_session(stored_session.id)
    assert fetched.messages == repeated.messages
  end

  test "keeps a failed request as Messages with failed status" do
    agent_id = unique_id("session-failed")
    assert {:ok, _agent} = Jidoka.create_agent(ai_agent_document(agent_id))
    assert {:ok, stored_session} = Jidoka.create_session(agent_id)

    refs = %{request_id: "request-failed", run_id: "run-failed"}

    session =
      Jido.Session.new(id: stored_session.id, now: 1)
      |> append_message(%{role: :user, content: "Unsafe request"}, refs, 2)
      |> Projection.observe(:ai_request_outcome, %{status: :failed}, refs, 3)

    entries = Enum.map(session.thread.entries, &Jido.Thread.Entry.encode/1)

    assert {:ok, failed} = Store.append(stored_session.id, entries)
    assert [%{role: :user, status: :failed}] = failed.messages
  end

  test "rejects invalid or incomplete entry deltas" do
    agent_id = unique_id("session-invalid")
    assert {:ok, _agent} = Jidoka.create_agent(ai_agent_document(agent_id))
    assert {:ok, stored_session} = Jidoka.create_session(agent_id)

    assert {:error, :invalid_session_entries} =
             Store.append(stored_session.id, [%{"bad" => true}])

    refs = %{request_id: "request-missing-outcome", run_id: "run-missing-outcome"}

    session =
      Jido.Session.new(id: stored_session.id, now: 1)
      |> append_message(%{role: :user, content: "No outcome"}, refs, 2)

    entries = Enum.map(session.thread.entries, &Jido.Thread.Entry.encode/1)
    assert {:error, :invalid_session_entries} = Store.append(stored_session.id, entries)
  end

  defp completed_entries(session_id, user, assistant) do
    refs = %{request_id: "request-completed", run_id: "run-completed"}

    session =
      Jido.Session.new(id: session_id, now: 1)
      |> append_message(%{role: :user, content: user}, refs, 2)
      |> append_message(%{role: :assistant, content: assistant}, refs, 3)
      |> Projection.observe(:ai_request_outcome, %{status: :completed}, refs, 4)

    Enum.map(session.thread.entries, &Jido.Thread.Entry.encode/1)
  end

  defp append_message(session, message, refs, at) do
    {:ok, session} = Projection.append(session, message, refs, at)
    session
  end

  defp ai_agent_document(id) do
    {:ok, document} =
      Jidoka.Capabilities.instantiate_agent("jidoka/agents/react", %{
        id: id,
        name: "Session Agent"
      })

    document
  end

  defp unique_id(prefix), do: "#{prefix}-#{System.unique_integer([:positive])}"
end
