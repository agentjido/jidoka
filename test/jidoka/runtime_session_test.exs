defmodule Jidoka.RuntimeSessionTest do
  use Jidoka.StorageCase, async: false

  import Mimic

  alias Jido.{Session, Signal, Thread}
  alias Jido.AgentServer.TurnResult
  alias Jidoka.Runtime
  alias Jidoka.Runtime.SessionStore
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

  @tag mode: :ai, agent_id: "ai-session"
  test "runs text from a cold start and treats identical prompts as separate jobs", %{id: id} do
    assert {:ok,
            %{
              "output" => "Saw: Hello",
              "status" => "completed",
              "turn_id" => first,
              "session_id" => session
            } = result} = Jidoka.run(id, "Hello")

    assert {:ok, ^result} = Runtime.headless_outcome(id, first)
    assert {:ok, %Session{status: :closed}} = Runtime.get_session(session)
    assert {:ok, %{"turn_id" => second, "output" => "Saw: Hello"}} = Jidoka.run(id, "Hello")
    refute first == second
  end

  @tag mode: :ai, agent_id: "ai-session"
  test "a host recovers a reviewed tool call once after activation loss", %{
    id: id,
    address: address
  } do
    assert {:ok, %{document: document}} = Jidoka.Agents.get(id)
    tools = [%{"id" => "fixture/session-reply", "vsn" => 1}]

    updated =
      put_in(
        document,
        ["definition", "definition", "plugins", Access.at!(0), "data", "tools"],
        tools
      )

    assert {:ok, %{definition_version: 2}} =
             Jidoka.revise_agent(id, updated, expected_stream_version: 1)

    signal = request(:ai, "approve")
    signal = put_in(signal.data[:tool_policy], %{review: ["session_reply"], reason: "review"})

    expect(ReqLLM, :generate_text, fn model, context, _ ->
      call = ReqLLM.ToolCall.new("review-call", "session_reply", ~s({"input":"approved"}))

      {:ok,
       %ReqLLM.Response{
         id: "tool",
         model: model,
         context: context,
         finish_reason: :tool_calls,
         message: ReqLLM.Context.assistant("", tool_calls: [call])
       }}
    end)

    expect(ReqLLM, :generate_text, fn model, context, _ ->
      assert Enum.count(context.messages, &(&1.role == :tool)) == 1

      {:ok,
       %ReqLLM.Response{
         id: "final",
         model: model,
         context: context,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant("approved result")
       }}
    end)

    assert {:error, {:turn_outcome_unknown, _}} = Jidoka.run(id, signal)
    assert {:ok, %{sessions: []}} = Runtime.headless_sessions(id)
    restart_jido!()
    assert {:ok, worker} = Jido.activate_agent(Jidoka.Jido, address)
    assert :ok = Jido.AgentServer.await_ready(worker)
    wait = JidokaTest.InferenceStream.waiting(worker)
    approve = Enum.find(wait.options, &(&1.name == "approved"))
    approval = Signal.new!("jido.ai.review.approved", approve.match, source: "/test")

    assert {:ok, %{status: :committed, turn_id: terminal}} =
             Jido.AgentServer.call(worker, approval,
               timeout: 30_000,
               context: %{jido_ai_inference_client: Jidoka.Inference.Client}
             )

    refute terminal == signal.id

    assert {:ok, %{turn_id: ^terminal}} =
             Jido.turn_result(Jidoka.Jido, address, {:chain, signal.id})

    assert {:ok, %{"output" => "approved result"} = result} = Jidoka.run(id, signal)
    assert {:error, :not_found} = Jido.turn_result(Jidoka.Jido, address, {:chain, signal.id})
    assert {:ok, ^result} = Jidoka.run(id, signal)
    assert {:ok, %{sessions: [_]}} = Runtime.headless_sessions(id)
  end

  @tag mode: :ai, agent_id: "ai-session"
  test "same model and Turn ID use separate credentials and record each account", %{id: id} do
    JidokaTest.InferenceStream.install_connections!()
    assert Process.whereis(Jidoka.Inference.Usage.StreamTracker)
    other = "personal-agent"

    doc =
      DefinitionFixtures.document(other, "Personal", %{"id" => "fixture/ai-session", "vsn" => 1})

    assert {:ok, _} = Jidoka.create_agent(doc)

    answer = fn opts ->
      case opts[:api_key] do
        "fixture-work" -> "work answer"
        "fixture-personal" -> "personal answer"
      end
    end

    expect(ReqLLM, :generate_text, 2, fn model, context, opts ->
      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         message: ReqLLM.Context.assistant(answer.(opts)),
         finish_reason: :stop,
         usage: %{input_tokens: 0, output_tokens: 0}
       }}
    end)

    expect(ReqLLM, :stream_text, 2, fn model, context, opts ->
      :telemetry.execute([:req_llm, :request, :stop], %{duration: 10}, %{
        mode: :stream,
        model: ReqLLM.model!(model),
        extra_metadata: opts[:telemetry].extra_metadata,
        usage: %{input_tokens: 3}
      })

      JidokaTest.InferenceStream.reply(
        model,
        context,
        :stop,
        ReqLLM.Context.assistant(answer.(opts))
      )
    end)

    for stream <- [false, true] do
      signal = put_in(request(:ai, "same").data.stream, stream)
      jobs = for agent <- [id, other], do: Task.async(fn -> Jidoka.run(agent, signal) end)

      assert [
               {:ok, %{"output" => "work answer"} = saved},
               {:ok, %{"output" => "personal answer"}}
             ] =
               Task.await_many(jobs, 30_000)

      restart_jido!()
      assert {:ok, ^saved} = Jidoka.run(id, signal)
      assert {:ok, trace} = Runtime.headless_trace(id, saved["session_id"])
      refute inspect(trace, limit: :infinity) =~ "fixture-work"

      if not stream do
        assert Enum.any?(
                 trace.entries,
                 &match?(%{details: %{usage_available: true, total_tokens: 0}}, &1)
               )
      end
    end

    assert {:ok, records} = Jidoka.Inference.list_usage()

    assert Enum.sort(Enum.map(records, &{&1.connection_id, &1.connection_version, &1.operation})) ==
             for(
               {name, version} <- [{"personal", 2}, {"work", 1}],
               op <- ["generate_text", "stream_text"],
               do: {name, version, op}
             )
  end

  @tag mode: :ai, agent_id: "ai-session"
  test "revocation, an unapproved model and an unbound revision never reach transport", %{id: id} do
    JidokaTest.InferenceStream.install_connections!()
    reject(&ReqLLM.generate_text/3)
    reject(&ReqLLM.stream_text/3)

    for opts <- [
          [api_key: "override"],
          [base_url: "https://invalid.test"],
          [req_http_options: []]
        ] do
      assert {:error, :inference_connection_denied} =
               Jidoka.Inference.Client.generate_text(
                 "openai:gpt-5-mini",
                 "same",
                 opts,
                 {"work", 1}
               )
    end

    assert {:error, :inference_connection_denied} =
             Jidoka.Inference.Client.stream_text("openai:gpt-4o-mini", "same", [], {"work", 1})

    System.delete_env("JIDOKA_TEST_WORK_5S4")
    assert {:error, :inference_connection_unavailable} = Jidoka.run(id, "missing")
    System.put_env("JIDOKA_TEST_WORK_5S4", "fixture-rotated")
    Application.put_env(:jidoka, :inference_connections, %{})
    assert {:error, :inference_connection_unavailable} = Jidoka.run(id, "revoked")
    Application.put_env(:jidoka, :inference_bindings, %{id => %{2 => {"work", 1}}})
    assert {:error, :inference_connection_unavailable} = Jidoka.run(id, "wrong revision")
    assert {:ok, %{sessions: []}} = Runtime.headless_sessions(id)
  end

  @tag mode: :ai, agent_id: "ai-session"
  test "unverified connection selections cannot fall back to a default account", %{id: id} do
    reject(&ReqLLM.generate_text/3)
    reject(&ReqLLM.stream_text/3)

    for ref <- ["unknown", "revoked", {"work", 1}] do
      assert {:error, :invalid_run_request} = Jidoka.run(id, "test", connection: ref)
      signal = request(:ai, "test")

      assert {:error, :invalid_run_request} =
               Jidoka.run(id, put_in(signal.data[:connection], ref))
    end

    assert {:ok, %{sessions: []}} = Runtime.headless_sessions(id)
  end

  @tag mode: :action, agent_id: "action-session"
  test "runs an explicit Signal and rejects unsupported input before activation", %{
    id: id,
    address: address
  } do
    signal = request(:action, "Hello")
    assert {:error, :unsupported_run_route} = Jidoka.run(id, "Hello")
    assert {:error, :unsupported_run_route} = Jidoka.run(id, %{signal | type: "no.route"})
    assert {:error, :invalid_run_request} = Jidoka.run(id, signal, turn_id: "ambiguous")
    assert {:error, :invalid_run_request} = Jidoka.run(id, "Hello", turn_id: "")
    assert {:error, :agent_not_found} = Jidoka.run("missing", "Hello")
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)
    assert {:ok, %{"output" => "Saw: Hello", "turn_id" => turn}} = Jidoka.run(id, signal)
    assert turn == signal.id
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
  test "an edit during execution affects only new work, warm and after restart", %{id: id} do
    parent = self()

    stub(ReqLLM, :generate_text, fn model, context, _ ->
      if model == "openai:gpt-5-mini" do
        send(parent, {:old_revision, self()})

        receive do
          :continue -> :ok
        end
      end

      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         message: ReqLLM.Context.assistant(model),
         finish_reason: :stop
       }}
    end)

    start_supervised!(
      {Task,
       fn ->
         send(parent, {:original, Jidoka.run(id, "same", turn_id: "before-edit")})
       end},
      restart: :temporary
    )

    assert_receive {:old_revision, worker}, 10_000
    assert {:ok, %{document: document}} = Jidoka.Agents.get(id)
    path = ["definition", "definition", "plugins", Access.at!(0), "data", "config", "model"]
    updated = put_in(document, path, "openai:gpt-4o-mini")

    assert {:ok, %{definition_version: 2}} =
             Jidoka.revise_agent(id, updated, expected_stream_version: 1)

    assert {:error, :busy} = Jidoka.run(id, "same")
    send(worker, :continue)
    assert_receive {:original, {:ok, %{"output" => "openai:gpt-5-mini"} = first}}, 10_000
    assert {:ok, ^first} = Jidoka.run(id, "same", turn_id: "before-edit")
    assert {:ok, %{"output" => "openai:gpt-4o-mini"}} = Jidoka.run(id, "same")
    restart_jido!()
    assert {:ok, %{"output" => "openai:gpt-4o-mini"}} = Jidoka.run(id, "same")
    assert {:ok, ^first} = Jidoka.run(id, "same", turn_id: "before-edit")
  end

  @tag mode: :ai, agent_id: "ai-session"
  test "one caller submits a job and a competing caller can recover it after restart", %{id: id} do
    owner = self()
    job = "review-1042"
    prompt = "List the changes that need tests."

    expect(ReqLLM, :generate_text, fn model, context, _opts ->
      send(owner, {:model_started, self()})

      receive do
        :finish -> :ok
      end

      {:ok,
       %ReqLLM.Response{
         id: "review",
         model: model,
         context: context,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant("Done")
       }}
    end)

    start_supervised!(
      {Task,
       fn ->
         send(owner, {:job_result, Jidoka.run(id, prompt, turn_id: job)})
       end},
      restart: :temporary
    )

    assert_receive {:model_started, worker}, 10_000
    assert {:error, :busy} = Jidoka.run(id, prompt, turn_id: job)
    assert {:error, {:turn_outcome_unknown, ^job}} = Runtime.headless_outcome(id, job)
    assert {:ok, %{sessions: []}} = Runtime.headless_sessions(id)
    send(worker, :finish)
    assert_receive {:job_result, {:ok, %{"output" => "Done"} = saved}}, 10_000
    restart_jido!()
    assert {:ok, ^saved} = Jidoka.run(id, prompt, turn_id: job)
    assert {:ok, %{sessions: [%{turn_id: ^job}]}} = Runtime.headless_sessions(id)
    refute_received {:model_started, _}
  end

  @tag mode: :ai, agent_id: "ai-session"
  test "a host retry survives restart and cannot change input or create an extra result", %{
    id: id
  } do
    assert :ok = Jidoka.subscribe_agent_runs(id)
    assert {:ok, saved} = Jidoka.run(id, "Once", turn_id: "review-1")
    assert_received {:jidoka, :agent_run_saved, ^id, "review-1"}
    restart_jido!()
    reject(&ReqLLM.generate_text/3)
    assert {:ok, ^saved} = Jidoka.run(id, "Once", turn_id: "review-1")
    assert {:error, :turn_conflict} = Jidoka.run(id, "Changed", turn_id: "review-1")
    refute_received {:jidoka, :agent_run_saved, _, _}
    assert {:ok, %{sessions: [_]}} = Runtime.headless_sessions(id)
  end

  @tag mode: :action, agent_id: "action-session"
  test "an interrupted append recovers the retained result and then acknowledges it", %{
    id: id,
    address: address
  } do
    signal = request(:action, "Only once")

    stub(SessionStore, :append, fn write, turn, session ->
      Mimic.call_original(SessionStore, :append, [write, turn, session])
    end)

    expect(SessionStore, :append, fn _, _, _ -> {:error, :interrupted} end)
    assert {:error, {:turn_outcome_unknown, interrupted}} = Jidoka.run(id, signal)
    assert interrupted == signal.id
    assert {:ok, %{sessions: []}} = Runtime.headless_sessions(id)
    assert {:ok, _} = Jido.turn_result(Jidoka.Jido, address, {:chain, signal.id})
    restart_jido!()
    reject(&Jido.submit/4)
    assert {:error, :turn_conflict} = Jidoka.run(id, %{signal | source: "/other"})

    assert {:error, :invalid_run_request} =
             Jidoka.run(id, %{signal | data: %{"input" => "twice", input: "once"}})

    assert {:ok, %{"output" => "Saw: Only once"} = saved} =
             Jidoka.run(id, %{signal | data: %{"input" => "Only once"}})

    assert {:error, :not_found} = Jido.turn_result(Jidoka.Jido, address, {:chain, signal.id})
    assert {:ok, ^saved} = Jidoka.run(id, signal)
    changed = %{signal | data: %{input: "different"}}
    assert {:error, :turn_conflict} = Runtime.start_headless(id, changed)

    assert {:error, :turn_conflict} =
             Runtime.run_headless(id, changed, result: {__MODULE__, :hold_result})
  end

  @tag mode: :action, agent_id: "action-session"
  test "a crash before dispatch permits one matching retry after restart", %{id: id} do
    signal = request(:action, "once")
    session = Session.new(id: SessionStore.headless_id(id, signal.id))
    assert {:ok, digest} = Runtime.Run.digest(signal)
    assert {:ok, write} = SessionStore.prepare(id, session, signal.id)
    assert {:ok, stale} = SessionStore.reserve_run(write, signal.id, digest, 1)
    restart_jido!()
    assert {:error, :turn_conflict} = Jidoka.run(id, %{signal | data: %{input: "changed"}})
    assert {:ok, %{"output" => "Saw: once"} = saved} = Jidoka.run(id, signal)
    assert {:error, :busy} = SessionStore.begin_submission(stale, signal.id)
    assert {:ok, ^saved} = Jidoka.run(id, signal)
    assert {:ok, %{sessions: [_]}} = Runtime.headless_sessions(id)
  end

  @tag mode: :action, agent_id: "action-session"
  test "an uncertain submitter and an old receipt cannot authorize new work", %{id: id} do
    legacy = request(:action, "old")
    assert {:ok, saved} = Runtime.run_headless(id, legacy)
    assert {:error, :unverified_turn} = Jidoka.run(id, legacy)
    assert {:ok, ^saved} = Runtime.headless_outcome(id, legacy.id)
    signal = request(:action, "new")
    session = Session.new(id: SessionStore.headless_id(id, signal.id))
    assert {:ok, digest} = Runtime.Run.digest(signal)
    assert {:ok, write} = SessionStore.prepare(id, session, signal.id)
    assert {:ok, reserved} = SessionStore.reserve_run(write, signal.id, digest, 1)
    assert {:ok, _} = SessionStore.begin_submission(reserved, signal.id)
    restart_jido!()
    assert {:error, :busy} = SessionStore.reserve_run(write, signal.id, digest, 1)
    reject(&Jido.submit/4)
    assert {:error, {:turn_outcome_unknown, _}} = Jidoka.run(id, signal)
    assert {:error, :turn_conflict} = Jidoka.run(id, %{signal | data: %{input: "different"}})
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
  test "checks the complete caller history before activating a saved Agent", %{
    id: id,
    address: address
  } do
    opts = [max_session_bytes: 32_768]

    assert {:ok, %{session: saved}} =
             Runtime.run_turn(id, Session.new(), window_request("Seed"), opts)

    restart_jido!()

    [first | rest] = saved.thread.entries
    bad_entries = [%{first | seq: 99} | rest]
    malformed = put_in(saved.thread.entries, bad_entries)
    forged = put_in(saved.thread.entries, [%{first | id: "changed"} | rest])

    for invalid <- [
          malformed,
          %{malformed | id: "new-seed"},
          put_in(saved.thread.entries, rest),
          put_in(saved.thread.stats, %{entry_count: 0}),
          put_in(saved.thread.stats, Map.put(saved.thread.stats, :extra, true)),
          put_in(saved.thread.updated_at, saved.thread.created_at - 1),
          %{saved | rev: 0},
          %{saved | metadata: %{invalid: self()}}
        ] do
      assert {:error, :invalid_session} =
               Runtime.run_turn(id, invalid, window_request("Invalid"), opts)
    end

    assert {:error, :session_conflict} =
             Runtime.run_turn(id, forged, window_request("Changed"), opts)

    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)
    assert {:ok, ^saved} = Runtime.get_session(saved.id)

    assert {:ok, %{session: next}} =
             Runtime.run_turn(id, Session.encode(saved), window_request("Resume"), opts)

    assert {:ok, ^next} = Runtime.get_session(saved.id)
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

    assert_receive {:inference, worker}, 10_000
    assert {:error, :session_not_found} = Runtime.headless_outcome(id, turn)
    assert {:error, :busy} = Jidoka.run(id, "Overlap")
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
    assert_receive {:built, slot}, 5_000
    assert_receive {:scheduled_result, first}, 5_000
    assert first["output"] == "Saw: Scheduled"
    assert first["turn_id"] == slot
    assert :ok = stop_supervised(schedule.id)
    start_supervised!(schedule)
    assert_receive {:built, ^slot}, 5_000
    assert_receive {:scheduled_result, ^first}, 5_000
    assert {:ok, %{sessions: [_session], next: nil}} = Runtime.headless_sessions(id)
  end

  @tag mode: :action, agent_id: "action-session"
  test "headless turns activate a replacement definition after a revision", %{id: id} do
    original = request(:action, "First")
    assert {:ok, first} = Jidoka.run(id, original)
    assert {:ok, %{stream_version: version, document: document}} = Jidoka.Agents.get(id)

    assert {:ok, %{definition_version: 2}} =
             Jidoka.revise_agent(id, %{document | "name" => "Revised"},
               expected_stream_version: version
             )

    assert {:ok, ^first} = Jidoka.run(id, original)
    assert {:ok, %{definition_version: 1}} = Runtime.agent_status(id)
    assert {:ok, %{"output" => "Saw: Revised"}} = Jidoka.run(id, request(:action, "Revised"))

    assert {:ok, %{definition_version: 2}} = Runtime.agent_status(id)
    restart_jido!()
    assert {:ok, ^first} = Jidoka.run(id, original)
    assert {:ok, %{"output" => "Saw: Next"}} = Jidoka.run(id, request(:action, "Next"))
    assert {:ok, %{definition_version: 2}} = Runtime.agent_status(id)
  end

  @tag mode: :action, agent_id: "action-session"
  test "a schedule restart during delivery retries the saved slot after a failure", %{id: id} do
    Application.put_env(:jidoka, :headless_schedule_test_pid, self())
    on_exit(fn -> Application.delete_env(:jidoka, :headless_schedule_test_pid) end)

    schedule =
      Runtime.headless_schedule(
        id: "hold",
        agent: id,
        interval: :timer.hours(24),
        signal: {__MODULE__, :scheduled_request},
        result: {__MODULE__, :controlled_delivery}
      )

    assert :ok = Jidoka.subscribe_agent_runs(id)
    start_supervised!(schedule)
    assert_receive {:built, slot}, 5_000
    assert_receive {:jidoka, :agent_run_saved, ^id, ^slot}, 5_000
    assert_receive {:delivery, original, saved}, 5_000
    assert :ok = stop_supervised(schedule.id)
    restarted = start_supervised!(schedule)
    assert_receive {:built, ^slot}, 5_000
    assert {:error, :busy} = Jidoka.run(id, request(:action, "concurrent"))
    finish_delivery(original, {:error, :offline})
    send(restarted, :poll)
    assert_receive {:delivery, retry, ^saved}, 5_000
    finish_delivery(retry, :terminal_failure)
    assert :ok = stop_supervised(schedule.id)
    start_supervised!(schedule)
    assert_receive {:delivery, last, ^saved}, 5_000
    finish_delivery(last, :ok)
    assert {:ok, %{sessions: [%{turn_id: ^slot}]}} = Runtime.headless_sessions(id)
    refute_received {:jidoka, :agent_run_saved, _, _}
  end

  def controlled_delivery(result) do
    send(
      Application.fetch_env!(:jidoka, :headless_schedule_test_pid),
      {:delivery, self(), result}
    )

    receive do
      {:finish, reply} -> reply
    end
  end

  defp finish_delivery(pid, reply) do
    ref = Process.monitor(pid)
    send(pid, {:finish, reply})
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 5_000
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

  def scheduled_request(id) do
    send(Application.fetch_env!(:jidoka, :headless_schedule_test_pid), {:built, id})
    {:ok, %{request(:action, "Scheduled") | id: id}}
  end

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
