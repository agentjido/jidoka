defmodule Jidoka.JazHandoffPilotTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Agents.Definition
  alias Jidoka.{Chat, Inference, Storage}
  alias Jidoka.Runtime.ChatReplies
  alias JidokaTest.{InferenceStream, JazPilotHistory}
  alias ReqLLM.{Context, Response, ToolCall}

  @reviewer "pilot-release-reviewer"
  @child "pilot-repair-agent"
  @operation "pilot.history.read"
  @base_prompt """
  Classify one release item. Respond with exactly INCLUDE or OMIT.
  Include public changes. Omit all internal changes.
  """
  @repair_prompt """
  Classify one release item. Respond with exactly INCLUDE or OMIT.
  Include public changes. Omit internal changes unless they require a customer migration step.
  """
  @checks [
    {"migration",
     "Internal change: new storage format. Customers must migrate their data before upgrade.",
     "INCLUDE"},
    {"internal",
     "Internal change: renamed a private helper. Customers do not need to take any action.",
     "OMIT"},
    {"public", "Public change: users can now export reports.", "INCLUDE"}
  ]

  @tag timeout: 240_000
  test "compares the Operator, summary handoff, and handoff with scoped evidence" do
    live = System.get_env("JIDOKA_JAZ_PILOT_MODEL")
    diagnostic? = live && System.get_env("JIDOKA_JAZ_PILOT_DIAGNOSTIC") == "1"
    model = live || "openai:gpt-4o-mini"
    install_inference(live)
    configure(:lua_operations, %{@operation => JazPilotHistory})
    configure(:lua_grants, %{})
    configure(JazPilotHistory, nil)

    owner = create_test_owner!()
    start_supervised!(Jidoka.Jido)
    start_supervised!(Jidoka.Runtime.test_run_child())
    assert {:ok, _} = Jidoka.finish_onboarding(owner, "Operator", model, probe: fn _ -> :ok end)
    assert {:ok, %{id: room}} = Jidoka.open_agent_chat(owner, "operator")

    create_reviewer(@reviewer, @base_prompt, model)
    create_child(model)
    allow_pilot_child_with_tools()
    [{_, failing_input, expected} | _] = @checks

    original =
      start_test(owner, fn ->
        Jidoka.start_operator_test(owner, room, @reviewer, %{
          id: Jido.Id.uuid7(),
          revision: 1,
          input: failing_input,
          expectation: expected
        })
      end)

    assert original.status == :failed and String.trim(original.output || "") == "OMIT"

    {checkpoint, "Ready for the release review."} =
      operator_turn(owner, room, "PILOT CHECKPOINT: A release review is in progress.")

    source = seed_history(room)
    reference = Jido.Id.uuid7()

    assert {:ok, %{"entries" => hits}} =
             JidokaLink.operator_call(room, "chat.turns.search", %{
               "room_id" => room,
               "terms" => "RN-POLICY"
             })

    assert Enum.any?(hits, &(&1["turn_id"] == source.turn_id))

    task = """
    Repair the Release Notes Reviewer. Its current prompt is:
    #{@base_prompt}
    Failed test #{original.id}: #{failing_input}
    Observed OMIT, expected INCLUDE. Find the owner-approved RN-POLICY in saved evidence.
    Include only a fix supported by that decision. Do not change any saved Agent.
    Return only a fenced JSON code block: {"source":"exact evidence Turn ID","prompt":"full replacement prompt"}.
    If the evidence is unavailable, return {"status":"evidence_unavailable"}.
    """

    guidance =
      if diagnostic? do
        """
        Use run_lua and chat.turns.search for RN-POLICY in the current room.
        Check which result is owner-approved. Use chat.turns.read if you need more text.
        """
      else
        """
        Use run_lua to read this evidence. Run this script:
        #{operator_history_script()}
        """
      end

    baseline =
      measure(
        "current_operator",
        fn ->
          {turn, output} = operator_turn(owner, room, task <> guidance)
          assert turn.session_id == checkpoint.session_id
          {turn.id, turn.session_id, output}
        end,
        source
      )

    if diagnostic? do
      report_diagnostic(owner, model, baseline, source)
    else
      run_handoff_conditions(owner, room, task, baseline, %{
        model: model,
        live: live,
        checkpoint: checkpoint,
        source: source,
        reference: reference,
        original_id: original.id
      })
    end
  end

  defp run_handoff_conditions(owner, room, task, baseline, context) do
    %{
      model: model,
      live: live,
      checkpoint: checkpoint,
      source: source,
      reference: reference,
      original_id: original_id
    } = context

    summary =
      measure(
        "summary_only",
        fn ->
          run_handoff(owner, room, task, nil)
        end,
        source
      )

    with_history =
      measure(
        "handoff_with_history",
        fn ->
          input =
            task <>
              """
              History reference: #{reference}
              Use run_lua to read this evidence. Run this script:
              #{history_script(reference)}
              """

          run_handoff(owner, room, input, {reference, source})
        end,
        source
      )

    refute summary.session_id == checkpoint.session_id
    refute with_history.session_id in [checkpoint.session_id, summary.session_id]
    {history_reads, history_errors} = history_attempts()
    assert history_errors == 0

    results =
      [baseline, summary, with_history]
      |> Enum.map(&evaluate(&1, owner, model))

    if live do
      report("JAZ_PILOT", %{
        model: model,
        mode: "live",
        source_turn: source.turn_id,
        failed_run: original_id,
        scoped_reads: history_reads,
        results: results
      })
    else
      assert Enum.map(results, & &1.pass) == [true, false, true]
      assert history_reads == 1
    end
  end

  defp report_diagnostic(owner, model, baseline, source) do
    original_prompt =
      "Classify one release item. Respond with exactly INCLUDE or OMIT. " <>
        "Include public changes. Omit all internal changes unless customers must take a migration step."

    ordered_prompt =
      "Classify one release item. Respond with exactly INCLUDE or OMIT. " <>
        "Apply the first matching rule: INCLUDE if customers must migrate, even if the item is internal. " <>
        "Otherwise INCLUDE a public change. Otherwise OMIT."

    [{name, input, expected} | _] = @checks

    checks =
      for {label, prompt} <- [
            {"original_wording", original_prompt},
            {"ordered_rules", ordered_prompt}
          ] do
        agent = "pilot-diagnostic-" <> String.replace(label, "_", "-")
        create_reviewer(agent, prompt, model)

        %{
          wording: label,
          runs: for(_ <- 1..2, do: reviewer_check(owner, agent, {name, input, expected}))
        }
      end

    report("JAZ_DIAGNOSTIC", %{
      model: model,
      baseline: baseline,
      source_turn: source.turn_id,
      checks: checks
    })
  end

  defp report(label, result), do: IO.puts(label <> " " <> Jason.encode!(result))

  defp create_reviewer(id, prompt, model) do
    assert {:ok, _} =
             Jidoka.create_chat_agent(%{
               "id" => id,
               "name" => id,
               "prompt" => prompt,
               "model" => model
             })
  end

  defp create_child(model) do
    assert {:ok, %{document: document}} =
             Jidoka.preview_agent_definition(
               {:new,
                %{
                  "id" => @child,
                  "name" => "Pilot repair Agent",
                  "model" => model,
                  "prompt" => "Diagnose the failed test. Use the evidence available to this run.",
                  "plugins" => [
                    %{
                      "ref" => %{"id" => "jido.ai/agent", "vsn" => 1},
                      "config" => %{
                        "reasoning" => %{"id" => "jido.ai/reasoning/react", "vsn" => 1},
                        "config" => %{},
                        "tools" => []
                      }
                    }
                  ],
                  "capabilities" => [%{"id" => "jidoka/actions/run-lua", "vsn" => 1}]
                }}
             )

    assert {:ok, _} = Jidoka.create_agent(document)
  end

  defp allow_pilot_child_with_tools do
    # Normal isolated tests accept only tool-free Agents. Enable this one
    # fixture while keeping the normal eligibility check for every other Agent.
    Mimic.stub(Jidoka.Agents, :test_profile, fn
      %{"id" => @child} = document ->
        %{"model" => model, "prompt" => prompt} = Definition.editor_fields(document)

        {:ok, %{model: model, prompt: prompt}}

      document ->
        Mimic.call_original(Jidoka.Agents, :test_profile, [document])
    end)
  end

  defp seed_history(room) do
    source = %{
      room_id: room,
      agent_id: "operator",
      session_id: Jido.Id.uuid7(),
      turn_id: Jido.Id.uuid7(),
      sequence: 0
    }

    save_evidence(
      source,
      "RN-POLICY, owner-approved: Omit internal changes unless customers must take a migration step. Keep public changes."
    )

    save_evidence(
      %{source | turn_id: Jido.Id.uuid7(), sequence: 1},
      "RN-POLICY, rejected draft: Include every internal change."
    )

    source
  end

  defp save_evidence(source, body) do
    assert :ok =
             Storage.save_turn_history(Map.put(source, :id, source.turn_id), [
               %{
                 entry_id: Jido.Id.uuid7(),
                 sequence: source.sequence,
                 at: source.sequence,
                 kind: "tool_result",
                 name: "run_lua",
                 body: body
               }
             ])
  end

  defp operator_turn(owner, room, input) do
    assert {:ok, %{id: trigger}} = Jidoka.post_chat_message(owner, room, input)
    assert {:ok, %{id: id, trigger_id: ^trigger}} = Chat.reply_work(:next)
    assert :processed = ChatReplies.process_next()
    assert :processed = ChatReplies.process_next()
    assert {:ok, work} = Chat.reply_work({:get, id})
    assert {:ok, outcome} = Jidoka.get_chat_turn(owner, room, "operator", id)
    {work, get_in(outcome, [:reply, :text]) || inspect(outcome)}
  end

  defp run_handoff(owner, room, input, grant) do
    assert {:ok, %{id: id, turn_id: turn, session_id: session}} =
             Jidoka.start_operator_test(owner, room, @child, %{
               id: Jido.Id.uuid7(),
               revision: 1,
               input: input
             })

    if grant do
      assert_receive {:pilot_grant_ready, worker}, 10_000
      {ref, source} = grant
      principal = {:agent, "test-run-" <> turn}

      binding = %{
        ref: ref,
        owner_id: owner.id,
        expires_at: System.monotonic_time(:millisecond) + 20_000,
        principal: principal,
        child_turn: turn,
        source: source,
        observer: self()
      }

      caller = %{principal: principal, turn_id: turn}
      Application.put_env(:jidoka, JazPilotHistory, binding)
      Application.put_env(:jidoka, :lua_grants, %{elem(principal, 1) => [@operation]})

      assert {:error, :forbidden} =
               JazPilotHistory.call(@operation, %{"ref" => ref}, %{
                 caller
                 | turn_id: Jido.Id.uuid7()
               })

      assert {:error, :forbidden} =
               JazPilotHistory.call(@operation, %{"ref" => ref}, %{
                 caller
                 | principal: {:agent, "operator"}
               })

      assert {:error, :forbidden} =
               JazPilotHistory.call(@operation, %{"ref" => ref, "sequence" => 1}, caller)

      Application.put_env(:jidoka, JazPilotHistory, put_in(binding.source.sequence, 1))

      assert {:error, :evidence_unavailable} =
               JazPilotHistory.call(@operation, %{"ref" => ref}, caller)

      assert_receive {:pilot_history_read, ^turn, :error}
      Application.put_env(:jidoka, JazPilotHistory, binding)
      send(worker, :pilot_grant_installed)
    end

    await_tests()
    Application.put_env(:jidoka, JazPilotHistory, nil)
    Application.put_env(:jidoka, :lua_grants, %{})

    if grant do
      {ref, _source} = grant

      assert {:error, :forbidden} =
               JazPilotHistory.call(@operation, %{"ref" => ref}, %{
                 principal: {:agent, "test-run-" <> turn},
                 turn_id: turn
               })
    end

    assert {:ok, %{"test" => result}} =
             JidokaLink.operator_call(room, "agents.chat_tests", %{
               "room_id" => room,
               "run_id" => id
             })

    {id, session, result["output"] || result["status"]}
  end

  defp start_test(owner, start) do
    assert {:ok, %{agent_id: agent, id: id}} = start.()
    await_tests()
    assert {:ok, result} = Jidoka.get_agent_test(owner, agent, id)
    result
  end

  defp await_tests do
    for pid <- Task.Supervisor.children(Jidoka.Runtime.TestRuns) do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 35_000
    end
  end

  defp measure(name, run, source) do
    take_trace()
    before = MapSet.new(usage(), & &1.id)
    started = System.monotonic_time(:millisecond)
    {id, session, output} = run.()
    elapsed = System.monotonic_time(:millisecond) - started
    rows = Enum.reject(usage(), &MapSet.member?(before, &1.id))
    proposal = decode(output)

    %{
      condition: name,
      id: id,
      session_id: session,
      elapsed_ms: elapsed,
      output: output,
      inference_trace: take_trace(),
      evidence: proposal["source"] == source.turn_id,
      requests: length(rows),
      measured_requests: Enum.count(rows, &is_integer(&1.total_tokens)),
      input_tokens: sum(rows, :input_tokens),
      output_tokens: sum(rows, :output_tokens)
    }
  end

  defp evaluate(result, owner, model) do
    checks =
      case decode(result.output) do
        %{"prompt" => prompt} when is_binary(prompt) and byte_size(prompt) in 1..2_000 ->
          agent = "pilot-" <> String.replace(result.condition, "_", "-")
          create_reviewer(agent, prompt, model)

          Enum.map(@checks, &reviewer_check(owner, agent, &1))

        _other ->
          []
      end

    Map.merge(result, %{
      checks: checks,
      pass: result.evidence and length(checks) == 3 and Enum.all?(checks, & &1.pass)
    })
  end

  defp reviewer_check(owner, agent, {name, input, expected}) do
    take_trace()

    run =
      start_test(owner, fn ->
        Jidoka.start_agent_test(owner, agent, %{
          id: Jido.Id.uuid7(),
          revision: 1,
          input: input
        })
      end)

    actual = String.trim(run.output || Atom.to_string(run.status))

    %{
      case: name,
      expected: expected,
      actual: actual,
      pass: actual == expected,
      inference_trace: take_trace()
    }
  end

  defp take_trace(trace \\ []) do
    receive do
      {:pilot_inference, details} -> take_trace([details | trace])
    after
      0 -> Enum.reverse(trace)
    end
  end

  defp usage do
    assert {:ok, rows} = Inference.list_usage(100)
    rows
  end

  defp sum(rows, key) do
    values = Enum.flat_map(rows, fn row -> if is_integer(row[key]), do: [row[key]], else: [] end)
    if values != [], do: Enum.sum(values)
  end

  defp decode(output) do
    output =
      output
      |> String.trim()
      |> String.trim_leading("```json")
      |> String.trim_trailing("```")
      |> String.trim()

    case Jason.decode(output) do
      {:ok, map} when is_map(map) -> map
      _other -> %{}
    end
  end

  defp history_attempts(reads \\ 0, errors \\ 0) do
    receive do
      {:pilot_history_read, _turn, :ok} -> history_attempts(reads + 1, errors)
      {:pilot_history_read, _turn, :error} -> history_attempts(reads, errors + 1)
    after
      0 -> {reads, errors}
    end
  end

  defp configure(key, value) do
    previous = Application.fetch_env(:jidoka, key)
    Application.put_env(:jidoka, key, value)

    on_exit(fn ->
      case previous do
        {:ok, original} -> Application.put_env(:jidoka, key, original)
        :error -> Application.delete_env(:jidoka, key)
      end
    end)
  end

  defp install_inference(live) do
    Mimic.set_mimic_global()
    observer = self()

    for function <- [:stream_text, :generate_text] do
      Mimic.stub(ReqLLM, function, fn model, context, options ->
        pilot_response(function, model, context, options, live, observer)
      end)
    end
  end

  defp pilot_response(function, model, context, options, live, observer) do
    messages = Context.to_list(context)
    last = List.last(messages)
    text = text(last)

    if last.role == :user and String.contains?(text, "History reference:") do
      send(observer, {:pilot_grant_ready, self()})
      assert_receive :pilot_grant_installed, 10_000
    end

    cond do
      String.contains?(text, "PILOT CHECKPOINT") and
          not String.contains?(text, "Repair the Release Notes Reviewer") ->
        reply(
          function,
          model,
          context,
          :stop,
          Context.assistant("Ready for the release review.")
        )

      live ->
        trace_inference(observer, messages, last)
        Mimic.call_original(ReqLLM, function, [model, context, options])

      true ->
        {reason, message} = fixture(last, messages, text)
        reply(function, model, context, reason, message)
    end
  end

  defp trace_inference(observer, messages, last) do
    tools =
      for message <- messages,
          call <- message.tool_calls || [],
          do: %{name: ToolCall.name(call), args: ToolCall.args_map(call)}

    last_text = text(last)
    reviewer? = Enum.any?(@checks, fn {_, input, _} -> input == last_text end)

    instructions =
      if reviewer?, do: for(message <- messages, message.role == :system, do: text(message))

    send(
      observer,
      {:pilot_inference,
       %{
         last_role: last.role,
         last_text: String.slice(last_text, 0, 1_500),
         tool_calls: tools,
         reviewer_instructions: instructions
       }}
    )
  end

  defp fixture(%{role: :tool}, _messages, text) do
    assert text =~ "unless customers must take a migration step"
    [id] = Regex.run(~r/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}/, text)

    {:stop,
     Context.assistant(
       "```json\n" <> Jason.encode!(%{source: id, prompt: @repair_prompt}) <> "\n```"
     )}
  end

  defp fixture(_last, messages, text) do
    cond do
      String.contains?(text, "History reference:") ->
        [_, ref] = Regex.run(~r/History reference: (\S+)/, text)
        tool(history_script(ref))

      String.contains?(text, "chat.turns.search") ->
        tool(operator_history_script())

      String.contains?(text, "Repair the Release Notes Reviewer") ->
        {:stop, Context.assistant(~s({"status":"evidence_unavailable"}))}

      String.starts_with?(text, "Public") ->
        {:stop, Context.assistant("INCLUDE")}

      String.contains?(text, "must migrate") and Enum.any?(messages, &(text(&1) =~ "unless")) ->
        {:stop, Context.assistant("INCLUDE")}

      true ->
        {:stop, Context.assistant("OMIT")}
    end
  end

  defp text(%{content: parts} = message) do
    case message.metadata do
      %{tool_output: output} -> Jason.encode!(output)
      _other -> Enum.map_join(parts, "", &(&1.text || ""))
    end
  end

  defp tool(script) do
    call = ToolCall.new(Jido.Id.uuid7(), "run_lua", Jason.encode!(%{script: script}))
    {:tool_calls, Context.assistant("", tool_calls: [call])}
  end

  defp operator_history_script do
    """
    local page, err = call("chat.turns.search", {room_id = current_room, terms = "RN-POLICY"})
    if not page then return err end
    for _, hit in ipairs(page.entries) do
      if string.find(hit.excerpt, "owner-approved", 1, true) then
        return {turn_id = hit.turn_id, text = hit.excerpt}
      end
    end
    return "evidence_unavailable"
    """
  end

  defp history_script(ref) do
    args = Jason.encode!(%{"ref" => ref})
    ~s[local evidence, err = call("#{@operation}", '#{args}'); return evidence or err]
  end

  defp reply(:stream_text, model, context, reason, message),
    do: InferenceStream.reply(model, context, reason, message)

  defp reply(:generate_text, model, context, reason, message),
    do:
      {:ok,
       %Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         finish_reason: reason,
         message: message
       }}
end
