defmodule Jidoka.SessionsTestAgentClient do
  @moduledoc false

  def call(agent_id, signal_type, request, opts) do
    :jidoka
    |> Application.fetch_env!(:sessions_agent_call)
    |> then(& &1.(agent_id, signal_type, request, opts))
  end

  def get(agent_id) do
    :jidoka
    |> Application.fetch_env!(:sessions_agent_get)
    |> then(& &1.(agent_id))
  end
end

defmodule Jidoka.Sessions.ApiTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Sessions
  alias Jidoka.Capabilities
  alias Jidoka.Capabilities.SkillSource
  alias Jidoka.Sessions.{AgentBoundary, Store}

  setup do
    previous_client = Application.get_env(:jidoka, :sessions_agent_client)
    previous_call = Application.get_env(:jidoka, :sessions_agent_call)
    previous_get = Application.get_env(:jidoka, :sessions_agent_get)

    Application.put_env(:jidoka, :sessions_agent_client, Jidoka.SessionsTestAgentClient)
    Application.put_env(:jidoka, :sessions_agent_get, &matching_agent/1)

    on_exit(fn ->
      restore_env(:sessions_agent_client, previous_client)
      restore_env(:sessions_agent_call, previous_call)
      restore_env(:sessions_agent_get, previous_get)
    end)

    :ok
  end

  test "sends the selected session and stores the returned entry delta" do
    session = create_session!()
    entries = completed_entries("message-1", "request-1", "run-1", "Hello")

    Application.put_env(:jidoka, :sessions_agent_call, fn agent_id, type, request, opts ->
      assert agent_id == session.agent_id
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

  test "validates the message and caller options before an Agent call" do
    session = create_session!()

    Application.put_env(:jidoka, :sessions_agent_call, fn _, _, _, _ ->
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

    assert {:error, :reserved_session_context} =
             Sessions.send_message(session.id, "message", context: %{jido_ai_tool_sources: []})

    assert {:error, :session_not_found} =
             Sessions.send_message("session_missing", "message")
  end

  test "adds an Agent's selected Jido AI Skills to the trusted context" do
    session = create_session!()

    assert {:ok, document} =
             Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: session.agent_id,
               capabilities: ["skills/web-browsing"]
             })

    Application.put_env(:jidoka, :sessions_agent_get, fn agent_id ->
      {:ok,
       %{
         id: agent_id,
         stored: %{
           stream_version: 3,
           definition_version: 1,
           document: document
         }
       }}
    end)

    entries = completed_entries("message-skill", "request-skill", "run-skill", "Browse")

    Application.put_env(:jidoka, :sessions_agent_call, fn _, _, _, opts ->
      context = opts[:context]

      assert [{SkillSource, %{names: ["web-browsing"]}}] =
               context.jido_ai_tool_sources

      assert {:ok, [tool]} = Jido.AI.ToolSource.load(context)
      assert tool.name == "load_skill"

      call = %{id: "skill-1", name: "load_skill", arguments: %{"name" => "web-browsing"}}
      executor = Jido.AI.ToolSource.executor(tool)

      assert {:ok, %{name: "web-browsing", instructions: instructions}} =
               Jido.AI.ToolSource.run(executor, call, context)

      assert instructions =~ "# Web browsing"

      {:ok, %{"session_id" => session.id, "session_entries" => entries}}
    end)

    assert {:ok, _response} = Sessions.send_message(session.id, "Browse")
  end

  test "normalizes invalid Agent responses to stable session errors" do
    session = create_session!()

    set_agent_result({:ok, %{session_id: "session_other", session_entries: []}})
    assert {:error, :invalid_session_response} = Sessions.send_message(session.id, "message")

    set_agent_result({:ok, %{session_id: session.id}})
    assert {:error, :missing_session_entries} = Sessions.send_message(session.id, "message")

    set_agent_result({:ok, %{session_id: session.id, session_entries: :invalid}})
    assert {:error, :invalid_session_response} = Sessions.send_message(session.id, "message")

    set_agent_result({:ok, :invalid})
    assert {:error, :missing_session_entries} = Sessions.send_message(session.id, "message")

    set_agent_result({:error, :agent_unavailable})
    assert {:error, :agent_unavailable} = Sessions.send_message(session.id, "message")
  end

  test "reports a safe persistence failure after a successful Agent call" do
    session = create_session!()

    assert {:ok, _stored} =
             Store.append(
               session.id,
               completed_entries("message-conflict", "request-stored", "run-stored", "Original")
             )

    entries =
      completed_entries("message-conflict", "request-recovery", "run-recovery", "Changed")

    Application.put_env(:jidoka, :sessions_agent_call, fn _, _, _, _ ->
      {:ok,
       %{
         session_id: session.id,
         session_entries: entries,
         request_id: "request-recovery",
         run_id: "run-recovery"
       }}
    end)

    handler_id = {__MODULE__, self(), make_ref()}

    :ok =
      :telemetry.attach(
        handler_id,
        [:jidoka, :sessions, :persistence_failed],
        fn event, measurements, metadata, pid ->
          send(pid, {:persistence_failed, event, measurements, metadata})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    recovery = %{
      session_id: session.id,
      request_id: "request-recovery",
      run_id: "run-recovery",
      reason: :session_message_conflict
    }

    assert {:error, {:session_persistence_failed, ^recovery}} =
             Sessions.send_message(session.id, "Changed")

    assert_receive {:persistence_failed, [:jidoka, :sessions, :persistence_failed], %{count: 1},
                    ^recovery}

    assert Map.keys(recovery) |> Enum.sort() == [:reason, :request_id, :run_id, :session_id]

    assert {:ok, stored} = Store.get(session.id)
    assert [%{id: "message-conflict", payload: %{"content" => "Original"}}] = stored.messages
  end

  test "does not send to a closed session" do
    session = create_closed_session!()

    Application.put_env(:jidoka, :sessions_agent_call, fn _, _, _, _ ->
      flunk("unexpected call")
    end)

    assert {:error, :session_closed} = Sessions.send_message(session.id, "message")
  end

  test "does not send a Session through a different Agent definition" do
    session = create_session!()

    Application.put_env(:jidoka, :sessions_agent_get, fn agent_id ->
      {:ok, %{id: agent_id, stored: %{stream_version: 4, definition_version: 2}}}
    end)

    Application.put_env(:jidoka, :sessions_agent_call, fn _, _, _, _ ->
      flunk("unexpected call")
    end)

    assert {:error, :session_agent_definition_changed} =
             Sessions.send_message(session.id, "message")
  end

  defp create_session! do
    id = unique_id("session_api")

    assert {:ok, session} =
             Store.create(boundary("agent-api"), %{
               id: id,
               metadata: %{"source" => "test"}
             })

    session
  end

  defp create_closed_session! do
    id = unique_id("session_closed")
    assert {:ok, _session} = Store.create(boundary("agent-api"), %{id: id})
    assert {:ok, session} = Store.close(id)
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

  defp set_agent_result(result) do
    Application.put_env(:jidoka, :sessions_agent_call, fn _, _, _, _ -> result end)
  end

  defp unique_id(prefix), do: "#{prefix}_#{System.unique_integer([:positive])}"

  defp boundary(agent_id) do
    %AgentBoundary{agent_id: agent_id, stream_version: 3, definition_version: 1}
  end

  defp matching_agent(agent_id) do
    {:ok, %{id: agent_id, stored: %{stream_version: 3, definition_version: 1}}}
  end

  defp restore_env(key, nil), do: Application.delete_env(:jidoka, key)
  defp restore_env(key, value), do: Application.put_env(:jidoka, key, value)
end
