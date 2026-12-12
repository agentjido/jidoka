defmodule Jidoka.RuntimeSessionTest do
  use Jidoka.StorageCase, async: false

  import Mimic

  alias Jido.{Session, Signal, Thread}
  alias Jido.AgentServer.TurnResult
  alias Jidoka.Runtime
  alias JidokaTest.DefinitionFixtures

  setup %{mode: mode, agent_id: agent_id} do
    start_supervised!(Jidoka.Jido)
    start_supervised!(Runtime.headless_task_child())
    configure_fixture(mode)

    template = %{"id" => "fixture/" <> agent_id, "vsn" => 1}
    document = DefinitionFixtures.document(agent_id, "Runtime Session", template)
    assert {:ok, %{id: id, definition_version: 1}} = Jidoka.create_agent(document)

    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, id)
    {:ok, id: id, address: address}
  end

  for {mode, agent_id} <- [action: "action-session", ai: "ai-session"] do
    @tag mode: mode, agent_id: agent_id
    test "runs one Turn for #{agent_id}", %{mode: mode, id: id, address: address} do
      start_fixture_agent(id, address)
      session = Session.new()
      session_id = session.id
      signal = request(mode, "Hello")
      turn_id = signal.id

      assert {:ok,
              %{
                turn: %TurnResult{
                  turn_id: ^turn_id,
                  agent_address: ^address,
                  status: :committed,
                  reply: %Signal{data: reply}
                },
                session: %Session{id: ^session_id, status: :open}
              }} = Runtime.run_turn(id, session, signal)

      assert field(reply, :output) == "Saw: Hello"
    end

    @tag mode: mode, agent_id: agent_id
    test "saves and closes a Session for #{agent_id} and reads it after restart", %{
      mode: mode,
      id: id,
      address: address
    } do
      session = Session.new()
      session_id = session.id
      thread_id = session.thread.id
      assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)

      assert {:ok, %Session{id: ^session_id, status: :closed, thread: %Thread{id: ^thread_id}}} =
               Runtime.run_session(id, session, request(mode, "Hello"))

      assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)
      restart_jido!()

      assert {:ok,
              %Session{id: ^session_id, status: :closed, thread: %Thread{id: ^thread_id}} = saved} =
               Runtime.get_session(session_id)

      assert messages(mode, saved) == [{"user", "Hello"}, {"assistant", "Saw: Hello"}]
      assert Jido.resident_agent_count(Jidoka.Jido) == 0
    end

    @tag mode: mode, agent_id: agent_id
    test "resumes an open Session for #{agent_id} after passivation", %{
      mode: mode,
      id: id,
      address: address
    } do
      start_fixture_agent(id, address)
      session = Session.new()
      session_id = session.id
      thread_id = session.thread.id

      assert {:ok, %{session: %Session{id: ^session_id, status: :open} = first}} =
               Runtime.run_turn(id, session, request(mode, "First"))

      assert {:ok, worker} = Jido.resolve_agent(Jidoka.Jido, address)
      assert :ok = Jido.stop_agent(Jidoka.Jido, worker)
      assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)
      assert {:ok, %Session{} = reloaded} = Runtime.get_session(session_id)
      assert reloaded == first
      assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)

      assert {:ok,
              %{
                session:
                  %Session{id: ^session_id, status: :open, thread: %Thread{id: ^thread_id}} =
                    resumed
              }} =
               Runtime.run_turn(id, reloaded, request(mode, "Second"))

      assert messages(mode, resumed) == [
               {"user", "First"},
               {"assistant", "Saw: First"},
               {"user", "Second"},
               {"assistant", "Saw: First | Second"}
             ]

      assert {:ok, ^resumed} = Runtime.get_session(session_id)
    end

    @tag mode: mode, agent_id: agent_id
    test "isolates two Sessions for #{agent_id}", %{mode: mode, id: id, address: address} do
      start_fixture_agent(id, address)
      first = Session.new()
      second = Session.new()
      second_id = second.id

      assert {:ok, %{session: %Session{} = first}} =
               Runtime.run_turn(id, first, request(mode, "Apple"))

      assert {:ok, %{session: %Session{id: ^second_id} = second}} =
               Runtime.run_turn(id, second, request(mode, "Banana"))

      assert {:ok, %{session: %Session{} = updated}} =
               Runtime.run_turn(id, first, request(mode, "Follow-up"))

      assert messages(mode, updated) == [
               {"user", "Apple"},
               {"assistant", "Saw: Apple"},
               {"user", "Follow-up"},
               {"assistant", "Saw: Apple | Follow-up"}
             ]

      assert {:ok, ^second} = Runtime.get_session(second_id)
      assert messages(mode, second) == [{"user", "Banana"}, {"assistant", "Saw: Banana"}]
    end

    @tag mode: mode, agent_id: agent_id
    test "rejects input to a closed Session for #{agent_id} while the Agent is cold", %{
      mode: mode,
      id: id,
      address: address
    } do
      create_fixture_checkpoint(id, address)
      closed = Session.new() |> Session.close()
      assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)

      assert {:error, :session_closed} =
               Runtime.run_turn(id, closed, request(mode, "Late"))

      assert Jido.resident_agent_count(Jidoka.Jido) == 0
    end
  end

  @tag mode: :ai, agent_id: "ai-session"
  test "limits the submitted ReAct Session and restores every entry after restart", %{id: id} do
    session = Session.new(thread: Thread.new(id: "archive"), metadata: %{"label" => "kept"})
    opts = [max_session_bytes: 32_768]
    assert {:ok, %{session: first}} = Runtime.run_turn(id, session, window_request("First"), opts)
    assert {:ok, %{session: second}} = Runtime.run_turn(id, first, window_request("Second"), opts)

    assert {:error, :session_conflict} =
             Runtime.run_turn(id, first, window_request("Stale"), opts)

    assert {:ok, %{session: saved, turn: %{reply: %{data: reply}}}} =
             Runtime.run_turn(id, second, window_request("Third"), opts)

    assert field(reply, :output) == "Saw: Second | Third"
    assert field(reply, :thread_rev) < saved.thread.rev
    assert saved.thread.id == "archive"
    assert saved.metadata == session.metadata
    {earlier, added} = Enum.split(saved.thread.entries, second.thread.rev)
    assert earlier == second.thread.entries
    assert Enum.map(added, & &1.id) == Enum.map(field(reply, :session_entries), &field(&1, :id))
    assert Enum.map(added, & &1.seq) == Enum.to_list(second.thread.rev..(saved.thread.rev - 1))

    restart_jido!()
    assert {:ok, ^saved} = Runtime.get_session(session.id)
    assert {"user", "First"} in messages(:ai, saved)
  end

  @tag mode: :ai, agent_id: "ai-session"
  test "rejects an invalid or oversized history before activation", %{id: id, address: address} do
    assert {:ok, %{session: first}} = Runtime.run_turn(id, Session.new(), request(:ai, "First"))
    restart_jido!()

    assert {:error, :invalid_window} =
             Runtime.run_turn(id, first, request(:ai, "Missing limits"),
               max_session_bytes: 32_768
             )

    assert {:error, {:session_too_large, actual, 512}} =
             Runtime.run_turn(id, first, window_request("Second"), max_session_bytes: 512)

    assert actual > 512
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)
    assert {:ok, ^first} = Runtime.get_session(first.id)
  end

  @tag mode: :action, agent_id: "action-session"
  test "saves the full Session when an Action Turn runs without history", %{id: id} do
    assert {:ok, %{session: first}} =
             Runtime.run_turn(id, Session.new(), request(:action, "First"))

    assert {:ok, %{session: second, turn: %TurnResult{reply: %Signal{data: reply}}}} =
             Runtime.run_turn(id, first, request(:action, "Second"), action_history: :none)

    assert field(reply, :output) == "Saw: Second"
    assert {:ok, ^second} = Runtime.get_session(second.id)

    assert messages(:action, second) == [
             {"user", "First"},
             {"assistant", "Saw: First"},
             {"user", "Second"},
             {"assistant", "Saw: Second"}
           ]
  end

  @tag mode: :action, agent_id: "action-session"
  test "rejects a saved Turn ID before activating the Agent again", %{id: id, address: address} do
    signal = request(:action, "First")
    assert {:ok, %{session: saved}} = Runtime.run_turn(id, Session.new(), signal)
    assert {:ok, worker} = Jido.resolve_agent(Jidoka.Jido, address)
    assert :ok = Jido.stop_agent(Jidoka.Jido, worker)

    assert {:error, :session_turn_conflict} = Runtime.run_turn(id, saved, signal)
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)
    assert {:ok, ^saved} = Runtime.get_session(saved.id)
  end

  @tag mode: :ai, agent_id: "ai-session"
  test "headless multipart saves an agent-scoped trace, and its stable ID deduplicates after restart",
       %{id: id} do
    parts = [%{type: :text, text: "first"}, %{type: :text, text: "second"}]
    signal = request(:ai, parts)

    assert {:ok,
            %{"status" => "completed", "session_id" => session_id, "output" => "Saw: firstsecond"} =
              outcome} =
             Runtime.run_headless(id, signal)

    restart_jido!()

    assert {:ok, ^outcome} = Runtime.headless_outcome(id, signal.id)
    assert {:ok, ^outcome} = Runtime.run_headless(id, signal)
    assert {:ok, %{sessions: [%{id: ^session_id}], next: nil}} = Runtime.headless_sessions(id)
    assert {:ok, %{entries: entries}} = Runtime.headless_trace(id, session_id)
    assert Enum.any?(entries, &(&1.turn_id == signal.id))
    refute inspect(entries) =~ "firstsecond"
    assert {:error, :session_not_found} = Runtime.headless_trace("different-agent", session_id)
  end

  @tag mode: :ai, agent_id: "ai-session"
  test "a background turn keeps the Agent busy until the saved result callback finishes",
       %{id: id} do
    Application.put_env(:jidoka, :headless_schedule_test_pid, self())
    on_exit(fn -> Application.delete_env(:jidoka, :headless_schedule_test_pid) end)
    test = self()

    stub(ReqLLM, :generate_text, fn model, context, _options ->
      send(test, {:inference, self()})

      receive do
        :finish -> :ok
      end

      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant("Done")
       }}
    end)

    signal = request(:ai, "Wait for the fixture")

    assert {:ok, %{turn_id: turn, replayed?: false}} =
             Runtime.start_headless(id, signal, result: {__MODULE__, :hold_result})

    assert_receive {:inference, worker}, 3_000
    assert {:error, :session_not_found} = Runtime.headless_outcome(id, turn)
    assert {:error, :busy} = Runtime.run_headless(id, request(:ai, "Overlap"))
    [task] = Task.Supervisor.children(Jidoka.Runtime.HeadlessTasks)
    monitor = Process.monitor(task)
    send(worker, :finish)

    assert_receive {:headless_result, ^task, %{"output" => "Done"} = result}, 5_000
    assert {:ok, ^result} = Runtime.headless_outcome(id, turn)
    assert :running = Runtime.headless_status(id)
    assert {:error, :busy} = Runtime.start_headless(id, request(:ai, "Overlap callback"))

    send(task, :finish)
    assert_receive {:DOWN, ^monitor, :process, ^task, :normal}, 5_000
    assert :ready = Runtime.headless_status(id)

    assert {:ok, %{turn_id: ^turn, replayed?: true}} =
             Runtime.start_headless(id, signal, result: {__MODULE__, :hold_result})

    assert_receive {:headless_result, replay, ^result}, 5_000
    refute_received {:inference, _worker}
    replay_monitor = Process.monitor(replay)
    send(replay, :finish)
    assert_receive {:DOWN, ^replay_monitor, :process, ^replay, :normal}, 5_000
  end

  @tag mode: :action, agent_id: "action-session"
  test "a restarted schedule uses the saved outcome for its current slot", %{id: id} do
    Application.put_env(:jidoka, :headless_schedule_test_pid, self())
    on_exit(fn -> Application.delete_env(:jidoka, :headless_schedule_test_pid) end)

    schedule =
      Runtime.headless_schedule(
        id: "fixture",
        agent: id,
        interval: :timer.hours(24),
        signal: {__MODULE__, :scheduled_request},
        result: {__MODULE__, :scheduled_result}
      )

    start_supervised!(schedule)
    assert_receive {:scheduled_result, first}, 5_000
    assert first["output"] == "Saw: Scheduled"
    assert :ok = stop_supervised(schedule.id)
    start_supervised!(schedule)
    assert_receive {:scheduled_result, ^first}, 5_000
    assert {:ok, %{sessions: [_session], next: nil}} = Runtime.headless_sessions(id)
  end

  @tag mode: :action, agent_id: "action-session"
  test "headless turns activate a replacement definition after a revision", %{id: id} do
    assert {:ok, _first} = Runtime.run_headless(id, request(:action, "First"))
    assert {:ok, %{stream_version: version, document: document}} = Jidoka.Agents.get(id)

    assert {:ok, %{definition_version: 2}} =
             Jidoka.revise_agent(id, %{document | "name" => "Revised"},
               expected_stream_version: version
             )

    assert {:ok, %{"output" => "Saw: Revised"}} =
             Runtime.run_headless(id, request(:action, "Revised"))

    assert {:ok, %{definition_version: 2}} = Runtime.agent_status(id)
  end

  def hold_result(result) do
    send(
      Application.fetch_env!(:jidoka, :headless_schedule_test_pid),
      {:headless_result, self(), result}
    )

    receive do
      :finish -> :ok
    end
  end

  def scheduled_request(id), do: {:ok, %{request(:action, "Scheduled") | id: id}}

  def scheduled_result(result) do
    send(
      Application.fetch_env!(:jidoka, :headless_schedule_test_pid),
      {:scheduled_result, result}
    )

    :ok
  end

  defp start_fixture_agent(id, address) do
    create_fixture_checkpoint(id, address)
    assert {:ok, worker} = Jido.activate_agent(Jidoka.Jido, address)
    assert :ok = Jido.AgentServer.await_ready(worker)
  end

  defp create_fixture_checkpoint(id, address) do
    assert {:ok, definition} = Jidoka.Agents.load_definition(id, 1)
    definition = %{definition | module: definition.module || Jido.Agent}
    assert {:ok, ^address} = Jido.create_agent(Jidoka.Jido, address, definition)
  end

  defp configure_fixture(:action), do: :ok

  defp configure_fixture(:ai) do
    Mimic.set_mimic_global()

    stub(ReqLLM, :generate_text, fn model, context, _options ->
      inputs =
        for %{role: :user, content: content} <- context.messages do
          Enum.map_join(content, & &1.text)
        end

      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant("Saw: " <> Enum.join(inputs, " | "))
       }}
    end)
  end

  defp request(:action, text),
    do: Signal.new!("fixture.session.request", %{input: text}, source: "/fixture")

  defp request(:ai, text),
    do: Signal.new!("jido.ai.request", %{input: text, stream: false}, source: "/fixture")

  defp window_request(text) do
    signal = request(:ai, text)
    put_in(signal.data[:context], %{max_messages: 3, max_bytes: 16_384})
  end

  defp messages(:action, %Session{thread: thread}) do
    Enum.map(Thread.filter_by_kind(thread, :message), fn entry ->
      {entry.payload["role"], entry.payload["text"]}
    end)
  end

  defp messages(:ai, %Session{thread: thread}) do
    Enum.map(Thread.filter_by_kind(thread, :ai_message), fn entry ->
      {entry.payload["role"], message_text(entry.payload["content"])}
    end)
  end

  defp message_text(text) when is_binary(text), do: text
  defp message_text(parts) when is_list(parts), do: Enum.map_join(parts, & &1["text"])

  defp field(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))
end
