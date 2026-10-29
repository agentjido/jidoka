defmodule Jidoka.Sessions.StoreTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Sessions.{ActorBoundary, Store}

  test "validates public store inputs and reports missing sessions" do
    assert {:error, :invalid_session} = Store.create(:invalid, %{})
    assert {:error, :invalid_session} = Store.create(boundary("actor"), :invalid)
    assert {:error, :invalid_actor_id} = Store.list(:invalid)
    assert {:error, :session_not_found} = Store.get(:invalid)
    assert {:error, :invalid_session_entries} = Store.append(:invalid, [])
    assert {:error, :invalid_session_entries} = Store.append("session_missing", :invalid)

    assert {:error, :session_not_found} =
             Store.append("session_missing", completed_entries("message", "Question"))
  end

  test "rejects a changed message with an existing message id" do
    session = create_session!()

    assert {:ok, _stored} = Store.append(session.id, completed_entries("message-1", "Original"))

    assert {:error, :session_message_conflict} =
             Store.append(session.id, completed_entries("message-1", "Changed"))
  end

  test "rejects valid entries when the session is closed" do
    session = create_closed_session!()

    assert {:error, :session_closed} =
             Store.append(session.id, completed_entries("message-closed", "Question"))
  end

  test "closes a Session once and records its terminal time" do
    session = create_session!()

    assert {:ok, closed} = Store.close(session.id)
    assert closed.status == :closed
    assert %DateTime{} = closed.closed_at

    assert {:ok, repeated} = Store.close(session.id)
    assert repeated.closed_at == closed.closed_at

    assert {:error, :session_closed} =
             Store.append(session.id, completed_entries("closed-message", "Question"))
  end

  test "derives a bounded title once and preserves an explicit title" do
    content = String.duplicate("a", 60)
    default = create_session!()

    assert {:ok, titled} = Store.append(default.id, completed_entries("message-title", content))
    assert titled.title == String.duplicate("a", 45) <> "…"
    assert titled.last_message_at_ms == 10

    explicit = create_session!(%{title: "Keep this title"})

    assert {:ok, preserved} =
             Store.append(explicit.id, completed_entries("message-explicit", "Replacement"))

    assert preserved.title == "Keep this title"
  end

  test "lists only sessions for the selected actor" do
    first = create_session!(%{actor_id: "actor-one"})
    second = create_session!(%{actor_id: "actor-one"})
    _other = create_session!(%{actor_id: "actor-two"})

    assert {:ok, sessions} = Store.list("actor-one")
    assert MapSet.new(sessions, & &1.id) == MapSet.new([first.id, second.id])
  end

  test "uses create defaults and normalizes invalid persistence attributes" do
    assert {:ok, session} = Store.create(boundary("actor-default"))
    assert session.title == "New conversation"
    assert session.metadata == %{}
    assert session.actor_stream_version == 1
    assert session.actor_definition_version == 1
    assert is_nil(session.closed_at)

    assert {:error, :session_storage_error} =
             Store.create(boundary("actor-invalid"), %{id: nil, metadata: self()})
  end

  test "repeating an identical delta is idempotent" do
    session = create_session!()
    entries = completed_entries("message-repeat", "Question")

    assert {:ok, first} = Store.append(session.id, entries)
    assert {:ok, second} = Store.append(session.id, entries)
    assert Enum.map(second.messages, & &1.id) == Enum.map(first.messages, & &1.id)
    assert second.updated_at == first.updated_at
  end

  test "duplicate message identifiers roll back the complete delta" do
    session = create_session!()
    entries = completed_entries("message-duplicate", "Question")
    [message, outcome] = entries

    duplicate =
      message
      |> put_in(["payload", "content"], "Changed")
      |> Map.put("seq", 1)

    assert {:error, :session_storage_error} =
             Store.append(session.id, [message, duplicate, outcome])

    assert {:ok, stored} = Store.get(session.id)
    assert stored.messages == []
  end

  defp create_session!(attrs \\ %{}) do
    actor_id = Map.get(attrs, :actor_id, "actor-store")
    attrs = attrs |> Map.delete(:actor_id) |> Map.put(:id, unique_id("session_store"))
    assert {:ok, session} = Store.create(boundary(actor_id), attrs)
    session
  end

  defp create_closed_session! do
    id = unique_id("session_closed")
    assert {:ok, _session} = Store.create(boundary("actor-store"), %{id: id})
    assert {:ok, session} = Store.close(id)
    session
  end

  defp completed_entries(message_id, content) do
    refs = %{request_id: "request-1", run_id: "run-1"}

    [
      Jido.Thread.Entry.new(
        id: message_id,
        kind: :ai_message,
        payload: %{"role" => "user", "content" => content},
        refs: refs,
        at: 10
      ),
      Jido.Thread.Entry.new(
        id: "outcome-#{message_id}",
        kind: :ai_request_outcome,
        payload: %{status: :completed},
        refs: refs,
        at: 11
      )
    ]
    |> Enum.map(&Jido.Thread.Entry.encode/1)
  end

  defp unique_id(prefix), do: "#{prefix}_#{System.unique_integer([:positive])}"

  defp boundary(actor_id) do
    %ActorBoundary{actor_id: actor_id, stream_version: 1, definition_version: 1}
  end
end
