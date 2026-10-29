defmodule Jidoka.SessionsTestActorClient do
  @moduledoc false

  def call(actor_id, signal_type, request, opts) do
    :jidoka
    |> Application.fetch_env!(:sessions_actor_call)
    |> then(& &1.(actor_id, signal_type, request, opts))
  end
end

defmodule Jidoka.Sessions.ApiTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Sessions
  alias Jidoka.Sessions.Store

  setup do
    previous_client = Application.get_env(:jidoka, :sessions_actor_client)
    previous_call = Application.get_env(:jidoka, :sessions_actor_call)

    Application.put_env(:jidoka, :sessions_actor_client, Jidoka.SessionsTestActorClient)

    on_exit(fn ->
      restore_env(:sessions_actor_client, previous_client)
      restore_env(:sessions_actor_call, previous_call)
    end)

    :ok
  end

  test "sends the selected session and stores the returned entry delta" do
    session = create_session!()
    entries = completed_entries("message-1", "request-1", "run-1", "Hello")

    Application.put_env(:jidoka, :sessions_actor_call, fn actor_id, type, request, opts ->
      assert actor_id == session.actor_id
      assert type == "jido.ai.request"
      assert request == %{"input" => "Hello", "stream" => true}
      assert opts[:jido] == :test_jido
      assert opts[:timeout] == 321
      assert opts[:context].tenant == "test"

      selected = opts[:context].jido_ai_session
      assert selected.id == session.id
      assert selected.metadata == %{"source" => "test"}

      {:ok, %{"session_id" => session.id, "session_entries" => entries}}
    end)

    assert {:ok, response} =
             Sessions.send_message(session.id, "  Hello  ",
               stream: true,
               jido: :test_jido,
               timeout: 321,
               context: %{tenant: "test"}
             )

    assert response["session_id"] == session.id
    assert {:ok, stored} = Store.get(session.id)
    assert [%{id: "message-1", role: :user, status: :completed}] = stored.messages
  end

  test "validates the message and caller options before an Actor call" do
    session = create_session!()

    Application.put_env(:jidoka, :sessions_actor_call, fn _, _, _, _ ->
      flunk("unexpected call")
    end)

    assert {:error, :invalid_session_message} = Sessions.send_message(:invalid, "message", [])
    assert {:error, :invalid_session_message} = Sessions.send_message(session.id, :invalid, [])

    assert {:error, :invalid_session_options} =
             Sessions.send_message(session.id, "message", [:bad])

    assert {:error, :invalid_session_options} =
             Sessions.send_message(session.id, "message", unknown: true)

    assert {:error, :empty_session_message} = Sessions.send_message(session.id, "  ")

    assert {:error, :invalid_session_context} =
             Sessions.send_message(session.id, "message", context: :invalid)

    assert {:error, :reserved_session_context} =
             Sessions.send_message(session.id, "message", context: %{jido_ai_session: %{}})

    assert {:error, :session_not_found} =
             Sessions.send_message("session_missing", "message")
  end

  test "normalizes invalid Actor responses to stable session errors" do
    session = create_session!()

    set_actor_result({:ok, %{session_id: "session_other", session_entries: []}})
    assert {:error, :invalid_session_response} = Sessions.send_message(session.id, "message")

    set_actor_result({:ok, %{session_id: session.id}})
    assert {:error, :missing_session_entries} = Sessions.send_message(session.id, "message")

    set_actor_result({:ok, %{session_id: session.id, session_entries: :invalid}})
    assert {:error, :invalid_session_response} = Sessions.send_message(session.id, "message")

    set_actor_result({:ok, :invalid})
    assert {:error, :missing_session_entries} = Sessions.send_message(session.id, "message")

    set_actor_result({:error, :actor_unavailable})
    assert {:error, :actor_unavailable} = Sessions.send_message(session.id, "message")
  end

  test "does not send to a closed session" do
    session = create_closed_session!()

    Application.put_env(:jidoka, :sessions_actor_call, fn _, _, _, _ ->
      flunk("unexpected call")
    end)

    assert {:error, :session_closed} = Sessions.send_message(session.id, "message")
  end

  defp create_session! do
    id = unique_id("session_api")
    assert {:ok, session} = Store.create("actor-api", %{id: id, metadata: %{"source" => "test"}})
    session
  end

  defp create_closed_session! do
    id = unique_id("session_closed")

    assert {:ok, session} =
             Jidoka.Sessions.Session
             |> Ash.Changeset.for_create(:create, %{
               id: id,
               actor_id: "actor-api",
               status: :closed,
               metadata: %{},
               last_message_at_ms: 0
             })
             |> Ash.create(domain: Jidoka.Sessions.Domain, authorize?: false)

    session
  end

  defp completed_entries(id, request_id, run_id, content) do
    refs = %{request_id: request_id, run_id: run_id}

    [
      Jido.Thread.Entry.new(
        id: id,
        kind: :ai_message,
        payload: %{role: :user, content: content},
        refs: refs,
        at: 10
      ),
      Jido.Thread.Entry.new(
        id: "outcome-#{run_id}",
        kind: :ai_request_outcome,
        payload: %{status: :completed},
        refs: refs,
        at: 11
      )
    ]
    |> Enum.map(&Jido.Thread.Entry.encode/1)
  end

  defp set_actor_result(result) do
    Application.put_env(:jidoka, :sessions_actor_call, fn _, _, _, _ -> result end)
  end

  defp unique_id(prefix), do: "#{prefix}_#{System.unique_integer([:positive])}"

  defp restore_env(key, nil), do: Application.delete_env(:jidoka, key)
  defp restore_env(key, value), do: Application.put_env(:jidoka, key, value)
end
