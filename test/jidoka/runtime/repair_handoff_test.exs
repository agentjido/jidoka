defmodule Jidoka.Runtime.RepairHandoffTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.{Agents, Chat, Storage}
  alias Jidoka.Runtime.{ChatReplies, RepairHandoff, TestRuns}
  alias JidokaTest.InferenceStream
  alias ReqLLM.{Context, Response, ToolCall}

  @model "openai:gpt-4o-mini"
  @agent "repair-release-reviewer"
  @base "Answer INCLUDE or OMIT. Include public changes. Omit internal changes."
  @repaired "Answer INCLUDE or OMIT. Include internal changes that require a customer migration. " <>
              "Include public changes. Omit other internal changes."
  @original "Internal change: customers must migrate before upgrade."
  @regression "Internal change: rename a private helper. No customer action."
  @policy "RN-POLICY, owner-approved: Include internal changes that require a customer migration."
  @rejected "RN-POLICY, rejected: Include every internal change."

  setup do
    owner = create_test_owner!()
    start_supervised!(Jidoka.Jido)
    start_supervised!(Jidoka.Runtime.test_run_child())
    assert {:ok, _} = Jidoka.finish_onboarding(owner, "Operator", @model, probe: fn _ -> :ok end)
    assert {:ok, %{id: room}} = Jidoka.open_agent_chat(owner, "operator")
    %{owner: owner, room: room}
  end

  test "repairs an evidence-dependent failure through the private Operator Chat", %{
    owner: owner,
    room: room
  } do
    source = save_evidence(room, Jido.Id.uuid7(), 0, @policy)
    save_evidence(room, source.session_id, 1, @rejected)
    install_reviewer_fixture(source)
    original = start_test(owner, room, 1, @original, "INCLUDE")
    assert %{status: :failed, stage: :expectation, output: "OMIT"} = original

    assert {:ok, %{id: trigger}} =
             Jidoka.post_chat_message(
               owner,
               room,
               "Fix failed test #{original.id} using RN-POLICY."
             )

    assert {:ok, %{id: turn, trigger_id: ^trigger}} = Chat.reply_work(:next)
    assert :processed = ChatReplies.process_next()
    assert :processed = ChatReplies.process_next()
    assert {:ok, %{reply: %{text: reply}}} = Jidoka.get_chat_turn(owner, room, "operator", turn)
    assert reply =~ source.turn_id
    assert reply =~ "Verification is pending"
    assert {:ok, %{definition_version: 1}} = Agents.get(@agent)

    assert {:ok,
            [%{id: draft, version: version, proposal: %{"run_id" => failed, "rerun_id" => retry}}]} =
             Jidoka.list_agent_drafts(owner, room)

    assert failed == original.id
    assert {:ok, _approved} = Jidoka.approve_agent_draft(owner, room, draft, version)

    assert {:ok, %{definition_version: 2, fields: %{"prompt" => @repaired}}} =
             Agents.editor(@agent)

    assert {:ok, %{id: ^retry, input: @original, expectation: "INCLUDE"}} =
             JidokaLink.agents(
               {:start_chat_test, owner, room, @agent,
                %{id: retry, revision: 2, rerun_of: failed}}
             )

    assert %{status: :succeeded, output: "INCLUDE"} = await_test(owner, retry)
    assert %{status: :succeeded, output: "OMIT"} = start_test(owner, room, 2, @regression, "OMIT")

    scope = %{parent_turn: turn, owner_id: owner.id, room_id: room}
    context = %{turn_id: turn, agent_id: "operator"}

    assert {:error, :agent_stream_conflict} =
             RepairHandoff.run_tool(
               %{name: "repair_with_history", arguments: args(source, original.id, 1)},
               scope,
               context
             )

    assert {:error, :repair_already_attempted} =
             RepairHandoff.run_tool(
               %{name: "repair_with_history", arguments: args(source, original.id, 2)},
               scope,
               context
             )
  end

  test "an evidence read requires the bound child, time, room, and exact entry", %{
    owner: owner,
    room: room
  } do
    source = save_evidence(room, Jido.Id.uuid7(), 1, @policy)

    assert {:ok, %{id: group}} =
             Jidoka.create_chat_group(owner, [{:agent, "operator"}], %{title: "Group"})

    other = save_evidence(group, Jido.Id.uuid7(), 0, "An unrelated room")

    scope = %{
      child_turn: "child-turn",
      child_agent: "child-agent",
      expires_at: System.monotonic_time(:millisecond) + 10_000,
      refs: [reference(source)],
      owner_id: owner.id,
      room_id: room
    }

    context = %{turn_id: scope.child_turn, agent_id: scope.child_agent}
    call = %{name: "read_repair_evidence", arguments: %{}}

    assert {:ok, %{entries: [%{text: @policy}]}} = RepairHandoff.run_tool(call, scope, context)
    assert {:ok, []} = RepairHandoff.list_tools(scope, %{context | turn_id: "other-turn"})

    assert {:error, :forbidden} =
             RepairHandoff.run_tool(call, scope, %{context | agent_id: "operator"})

    assert {:error, :forbidden} =
             RepairHandoff.run_tool(
               call,
               %{scope | expires_at: System.monotonic_time(:millisecond)},
               context
             )

    assert {:error, :forbidden} =
             RepairHandoff.run_tool(
               call,
               %{scope | room_id: group, refs: [reference(other)]},
               context
             )

    assert {:error, :evidence_unavailable} =
             RepairHandoff.run_tool(call, %{scope | refs: [reference(other)]}, context)

    assert {:error, :evidence_unavailable} =
             RepairHandoff.run_tool(
               call,
               %{scope | refs: [reference(%{source | sequence: 0})]},
               context
             )
  end

  defp install_reviewer_fixture(source) do
    assert {:ok, _} =
             Jidoka.create_chat_agent(%{
               "id" => @agent,
               "name" => "Release Notes Reviewer",
               "prompt" => @base,
               "model" => @model
             })

    Mimic.set_mimic_global()

    Mimic.stub(ReqLLM, :stream_text, fn @model, context, opts ->
      assert Enum.any?(opts[:tools], &(&1.name == "repair_with_history"))
      {reason, reply} = operator_reply(List.last(Context.to_list(context)), source)
      InferenceStream.reply(@model, context, reason, reply)
    end)

    Mimic.stub(ReqLLM, :generate_text, fn @model, context, opts ->
      messages = Context.to_list(context)
      {reason, message} = model_reply(messages, opts, source)

      {:ok,
       %Response{
         id: Jido.Id.uuid7(),
         model: @model,
         context: context,
         finish_reason: reason,
         message: message
       }}
    end)
  end

  defp operator_reply(%{role: :user}, _source) do
    tool("skill", "load_skill", %{name: "improve-agent"})
  end

  defp operator_reply(%{tool_call_id: "skill", metadata: %{tool_output: output}}, _source) do
    assert output["instructions"] =~ "use scoped history handoff by default"

    tool("search", "run_lua", %{
      script: """
      local test = assert(call("agents.chat_tests", {room_id = current_room})).tests[1]
      local agent = assert(call("agents.inspect_chat", {room_id = current_room, query = test.agent_id})).agent
      local found = assert(call("chat.turns.search", {room_id = current_room, terms = "RN-POLICY"}))
      for _, hit in ipairs(found.entries) do
        if string.find(hit.excerpt, "owner-approved", 1, true) then
          return {test = test.id, version = agent.saved_revision, evidence = hit}
        end
      end
      """
    })
  end

  defp operator_reply(%{tool_call_id: "search", metadata: %{tool_output: output}}, source) do
    result = Jason.decode!(output["text"])
    assert Map.take(result["evidence"], ~w(session_id sequence turn_id)) == reference(source)
    tool("handoff", "repair_with_history", args(source, result["test"], result["version"]))
  end

  defp operator_reply(%{tool_call_id: "handoff", metadata: %{tool_output: output}}, source) do
    assert output["source_turn_ids"] == [source.turn_id], inspect(output)
    assert output["prompt"] == @repaired
    assert output["regression_check"] =~ @regression
    assert output["expected_stream_version"] == 1

    tool("proposal", "run_lua", %{
      script: """
      return assert(call("agents.propose_chat_revision", {
        room_id = current_room, id = "#{output["agent_id"]}",
        expected_stream_version = 1, failed_run_id = "#{output["failed_run_id"]}",
        fields = {prompt = "#{output["prompt"]}"}
      }))
      """
    })
  end

  defp operator_reply(%{tool_call_id: "proposal", metadata: %{tool_output: output}}, source) do
    assert is_binary(Jason.decode!(output["text"])["draft_id"])

    {:stop,
     Context.assistant(
       "Evidence Turn #{source.turn_id}. Verification is pending. Review the draft."
     )}
  end

  defp model_reply(messages, opts, source) do
    last = List.last(messages)

    case {last.role, message_text(last)} do
      {:user, @original} ->
        assert (opts[:tools] || []) == []
        revised? = repaired?(messages)
        {:stop, Context.assistant(if(revised?, do: "INCLUDE", else: "OMIT"))}

      {:user, @regression} ->
        assert (opts[:tools] || []) == []
        assert repaired?(messages)
        {:stop, Context.assistant("OMIT")}

      {:user, brief} ->
        assert Enum.map(opts[:tools], & &1.name) == ["read_repair_evidence"]
        assert length(messages) == 2
        assert brief =~ @original
        refute brief =~ @policy
        refute brief =~ source.turn_id
        tool("evidence", "read_repair_evidence", %{})

      {:tool, _text} ->
        assert %{tool_output: %{"entries" => [entry]}} = last.metadata
        assert entry["turn_id"] == source.turn_id
        assert entry["text"] == @policy

        {:stop,
         Context.assistant(
           Jason.encode!(%{
             prompt: @repaired,
             reason: "The owner approved a customer migration exception.",
             regression_check: @regression <> " Expected OMIT.",
             source_turn_ids: [entry["turn_id"]]
           })
         )}
    end
  end

  defp repaired?(messages) do
    Enum.any?(messages, &(&1.role == :system and message_text(&1) =~ @repaired))
  end

  defp tool(id, name, args) do
    {:tool_calls,
     Context.assistant("", tool_calls: [ToolCall.new(id, name, Jason.encode!(args))])}
  end

  defp message_text(message), do: Enum.map_join(message.content, &(&1.text || ""))

  defp args(source, run, version) do
    %{
      "failed_run_id" => run,
      "expected_stream_version" => version,
      "summary" => "Fix the migration check using the owner's earlier RN-POLICY decision.",
      "entries" => [reference(source)]
    }
  end

  defp reference(source) do
    %{
      "session_id" => source.session_id,
      "turn_id" => source.turn_id,
      "sequence" => source.sequence
    }
  end

  defp start_test(owner, room, revision, input, expectation) do
    assert {:ok, %{id: id}} =
             Jidoka.start_operator_test(owner, room, @agent, %{
               id: Jido.Id.uuid7(),
               revision: revision,
               input: input,
               expectation: expectation
             })

    await_test(owner, id)
  end

  defp await_test(owner, id) do
    for pid <- Task.Supervisor.children(TestRuns) do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 5_000
    end

    assert {:ok, result} = Jidoka.get_agent_test(owner, @agent, id)
    result
  end

  defp save_evidence(room, session, sequence, text) do
    turn = %{room_id: room, agent_id: "operator", session_id: session, id: Jido.Id.uuid7()}

    assert :ok =
             Storage.save_turn_history(turn, [
               %{
                 entry_id: Jido.Id.uuid7(),
                 sequence: sequence,
                 at: sequence,
                 kind: "message",
                 body: text,
                 name: "user"
               }
             ])

    %{session_id: session, turn_id: turn.id, sequence: sequence}
  end
end
