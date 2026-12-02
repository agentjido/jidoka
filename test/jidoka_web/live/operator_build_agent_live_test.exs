defmodule JidokaWeb.OperatorBuildAgentLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias JidokaLink, as: Link
  alias JidokaTest.InferenceStream
  alias ReqLLM.{Context, ToolCall}

  @moduletag authenticated: false
  @agent "release-reviewer"
  @model "openai:gpt-5-mini"
  @working_model "openai:gpt-4o-mini"
  @prompt "Summarize changes and name the owner of each pending task."
  @input "  Launch Friday. Priya will write the release notes.\n"
  @reply "Launch Friday. Priya owns the release notes."
  @follow_up "Who owns the task?"
  @follow_up_reply "Priya owns the task."

  setup %{conn: conn} do
    Mimic.set_mimic_global()
    {:ok, owner} = register_incomplete_user()

    assert {:ok, _setup} =
             Jidoka.finish_onboarding(owner, "The Operator", @model, probe: fn @model -> :ok end)

    conn =
      conn |> init_test_session(%{}) |> AshAuthentication.Phoenix.Plug.store_in_session(owner)

    %{conn: conn, owner: owner}
  end

  test "opens an editable Agent starter from Chat without sending it", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/chat")

    view |> element("#chat-empty-create-agent") |> render_click()
    assert "/chat/room_dm_" <> _ = assert_patch(view)
    assert has_element?(view, "#operator-welcome-title")
    refute has_element?(view, "#chat-agent-operator")
    assert_push_event(view, "chat:starter", %{text: "Help me create a Jido Agent that "})

    view |> element("#operator-starter-release-notes") |> render_click()
    assert_push_event(view, "chat:starter", %{text: prompt})
    assert prompt =~ "Create a Release Notes Reviewer Agent"
    refute has_element?(view, "#chat-transcript .chat-message")
  end

  test "drafts with AI, approves in Chat, corrects a failed test, and runs the same input", %{
    conn: conn,
    owner: owner
  } do
    caller = self()

    script = """
    return assert(call("agents.propose_chat", {
      room_id = current_room, id = "#{@agent}", name = "Release Reviewer", prompt = "#{@prompt}"
    }))
    """

    Mimic.expect(ReqLLM, :stream_text, 3, fn model, context, opts ->
      {reason, message} =
        case List.last(Context.to_list(context)) do
          %{role: :tool, tool_call_id: "build-skill", metadata: %{tool_output: output}} ->
            assert output["name"] == "build-agent"
            assert output["instructions"] =~ "agents.propose_chat"
            {:tool_calls, tool_message("propose-reviewer", "run_lua", %{script: script})}

          %{role: :tool, tool_call_id: "propose-reviewer", metadata: %{tool_output: output}} ->
            send(caller, {:proposed, JSON.decode!(output["text"])})
            {:stop, Context.assistant("Review and approve the Release Reviewer draft.")}

          %{role: :user} = user ->
            assert Enum.any?(user.content, fn part ->
                     is_binary(part.text) &&
                       String.contains?(part.text, "Make an Agent that reviews release notes.")
                   end)

            assert Enum.map(opts[:tools], & &1.name) == ["run_lua", "load_skill"]
            {:tool_calls, tool_message("build-skill", "load_skill", %{name: "build-agent"})}
        end

      InferenceStream.reply(model, context, reason, message)
    end)

    Mimic.stub(ReqLLM, :generate_text, fn model, context, opts ->
      assert opts[:tools] in [nil, []]
      messages = Context.to_list(context)

      assert Enum.any?(messages, fn
               %{role: :system, content: parts} -> Enum.any?(parts, &(&1.text == @prompt))
               _message -> false
             end)

      case Enum.filter(messages, &(&1.role == :user)) do
        [%{content: [%{text: @input}]}] when model == @model ->
          {:error, %ReqLLM.Error.API.Request{status: 400, response_body: "private response"}}

        [%{content: [%{text: @input}]}] when model == @working_model ->
          response(model, context, Context.assistant(@reply))

        users when model == @model ->
          assert %{content: parts} = List.last(users)
          last_input = Enum.map_join(parts, &(&1.text || ""))

          if String.contains?(last_input, @follow_up) do
            assert Enum.any?(messages, fn
                     %{role: :assistant, content: parts} ->
                       Enum.any?(parts, &(&1.text == @reply))

                     _message ->
                       false
                   end)

            response(model, context, Context.assistant(@follow_up_reply))
          else
            assert String.contains?(last_input, String.trim(@input))
            response(model, context, Context.assistant(@reply))
          end
      end
    end)

    assert {:ok, %{id: room}} = Link.chat({:open_agent_dm, owner, "operator"})
    {:ok, operator, _html} = live_dm(conn)
    assert :ok = Link.chat({:subscribe, owner, room})

    operator
    |> form("#chat-post", post: %{text: "Make an Agent that reviews release notes."})
    |> render_submit()

    assert_receive {:chat_changed, ^room}, 5_000
    Jidoka.StorageCase.start_chat_runtime!()
    start_supervised!(Jidoka.Runtime.test_run_child())

    assert_receive {:chat_changed, ^room}, 5_000
    assert {:ok, [%{id: draft_id}]} = Jidoka.list_agent_drafts(owner, room)
    assert_received {:proposed, %{"id" => @agent, "draft_id" => ^draft_id}}
    assert {:error, :agent_not_found} = Jidoka.get_agent_definition(@agent)
    assert {:ok, operator, _html} = live_dm(conn)
    assert {:ok, [%{id: ^draft_id}]} = Link.agents({:list_drafts, owner, room})
    assert has_element?(operator, "#agent-draft-#{draft_id}")
    assert has_element?(operator, "#edit-agent-draft-#{draft_id} textarea", @prompt)

    operator
    |> form("#edit-agent-draft-#{draft_id}", draft: %{name: "Release Notes Reviewer"})
    |> render_submit()

    operator |> element("#approve-agent-draft-#{draft_id}") |> render_click()

    assert {:ok, [%{definition_version: 1, document: %{"name" => "Release Notes Reviewer"}}]} =
             Jidoka.agent_definition_history(@agent)

    assert has_element?(operator, "#agent-draft-#{draft_id}", "Approved as revision 1.")
    assert has_element?(operator, "#chat-operator[aria-current=page]")
    assert has_element?(operator, "#chat-agents #chat-agent-#{@agent}", "Release Notes Reviewer")

    operator |> element("#chat-agent-#{@agent}") |> render_click()
    assert {:ok, %{id: main_room}} = Jidoka.open_agent_chat(owner, @agent)
    assert_patch(operator, ~p"/chat/#{main_room}")
    assert has_element?(operator, "#chat-edit-agent[href='/agents/#{@agent}']")

    assert :ok = Link.chat({:subscribe, owner, main_room})
    post_and_check_reply(operator, owner, main_room, String.trim(@input), @reply)
    post_and_check_reply(operator, owner, main_room, @follow_up, @follow_up_reply)
    refute has_element?(operator, "#chat-thread-root")

    assert has_element?(operator, "#chat-agent-#{@agent}[aria-current=page]")

    operator |> element("#chat-operator") |> render_click()
    assert_patch(operator, ~p"/chat/dm/operator")
    assert "/chat/room_dm_" <> _ = assert_patch(operator)

    {:ok, workbench, _html} =
      operator
      |> element("#approved-agent-test-#{draft_id}")
      |> render_click()
      |> follow_redirect(conn, ~p"/agents/#{@agent}?view=tests")

    {:ok, address} = Jido.agent_address(Jidoka.Jido, @agent)
    {:ok, live_worker} = Jido.resolve_agent(Jidoka.Jido, address)
    before = Jido.AgentServer.snapshot(live_worker)

    workbench |> form("#run-agent-test", test: %{input: @input}) |> render_submit()
    first_path = assert_patch(workbench)
    first_id = run_id(first_path)

    assert {:ok, %{status: :failed, input: @input, stage: :inference, revision: 1} = first} =
             await_run(owner, first_id)

    assert Jido.AgentServer.snapshot(live_worker).agent == before.agent
    assert Jido.whereis_agent(Jidoka.Jido, "test-run-" <> first.turn_id) == nil
    assert {:ok, workbench, _html} = live(conn, first_path)

    assert has_element?(
             workbench,
             ~s(#agent-test-result[data-status="failed"]),
             "The model request failed."
           )

    refute has_element?(workbench, "#agent-test-result", "private response")
    refute has_element?(workbench, "#rerun-agent-test")

    workbench |> element("#edit-failed-agent") |> render_click()
    editor_path = assert_patch(workbench)

    assert %{"run" => ^first_id, "view" => "definition"} =
             editor_path |> URI.parse() |> then(&URI.decode_query(&1.query))

    workbench |> form("#agent-revision-form", agent: %{model: @working_model}) |> render_submit()
    assert_patch(workbench, first_path)
    assert has_element?(workbench, "#rerun-agent-test", "Run same input on revision 2")

    assert {:error, {:agent_stream_conflict, 2}} =
             Jidoka.revise_agent_test_profile(owner, @agent, 1, %{
               "model" => @model,
               "prompt" => @prompt
             })

    workbench |> form("#rerun-agent-test") |> render_submit()
    second_path = assert_patch(workbench)
    second_id = run_id(second_path)

    assert {:ok,
            %{status: :succeeded, input: @input, revision: 2, output: @reply, rerun_of: ^first_id} =
              second} =
             await_run(owner, second_id)

    assert first.id != second.id
    assert first.turn_id != second.turn_id
    assert first.session_id != second.session_id
    assert Jido.AgentServer.snapshot(live_worker).agent == before.agent

    assert {:ok, workbench, _html} = live(conn, second_path)
    assert has_element?(workbench, "#agent-test-reply", @reply)
    workbench |> element("#original-agent-test") |> render_click()
    assert_patch(workbench, first_path)
    assert has_element?(workbench, ~s(#agent-test-result[data-status="failed"]))
    assert {:ok, ^first} = Jidoka.get_agent_test(owner, @agent, first_id)

    workbench |> element("#agent-panel-definition") |> render_click()
    assert_patch(workbench, editor_path)
    assert has_element?(workbench, "#agent-saved-revision", "2")
    assert has_element?(workbench, "#agent-live-revision", "1")
  end

  test "opens and reuses the approved Agent's private Chat from the sidebar", %{
    conn: conn,
    owner: owner
  } do
    name = "Release Notes Reviewer"
    input = String.trim(@input)
    row = "#chat-agents #chat-agent-#{@agent}"
    assert {:ok, %{id: operator_room}} = Link.chat({:open_agent_dm, owner, "operator"})

    assert {:ok, draft} =
             Jidoka.propose_agent_draft(operator_room, %{
               "id" => @agent,
               "name" => name,
               "prompt" => @prompt
             })

    {:ok, view, _html} = live_dm(conn)
    assert has_element?(view, "#chat-operator[aria-current=page]", "The Operator")
    refute has_element?(view, row)

    view |> element("#approve-agent-draft-#{draft.id}") |> render_click()
    assert has_element?(view, row, name)
    assert has_element?(view, "#chat-operator[aria-current=page]")
    assert {:ok, %{rooms: [%{id: ^operator_room}]}} = Jidoka.list_chat_rooms(owner)

    view |> form("#chat-agent-filter", agents: %{query: "missing"}) |> render_change()
    refute has_element?(view, row)
    assert has_element?(view, "#chat-agent-no-matches")
    assert has_element?(view, "#chat-operator[aria-current=page]")

    view |> form("#chat-agent-filter", agents: %{query: "RELEASE-REVIEWER"}) |> render_change()
    assert has_element?(view, row)
    refute has_element?(view, "#chat-agent-no-matches")

    render_click(view, "approve-agent-draft", %{
      "draft" => draft.id,
      "version" => to_string(draft.version)
    })

    assert has_element?(view, row, name)

    view |> element(row) |> render_click()
    path = assert_patch(view)
    assert {:ok, %{id: room}} = Link.chat({:open_agent_dm, owner, @agent})
    assert path == ~p"/chat/#{room}"
    assert has_element?(view, row <> "[aria-current=page]")
    assert has_element?(view, "#chat-operator")
    refute has_element?(view, "#chat-direct-messages a[href='#{path}']")

    Mimic.expect(ReqLLM, :generate_text, fn @model, context, _opts ->
      assert Enum.any?(Context.to_list(context), fn
               %{role: :system, content: parts} -> Enum.any?(parts, &(&1.text == @prompt))
               _message -> false
             end)

      assert %{role: :user, content: parts} = List.last(Context.to_list(context))
      assert Enum.any?(parts, &(is_binary(&1.text) && String.contains?(&1.text, input)))
      response(@model, context, Context.assistant(@reply))
    end)

    assert :ok = Link.chat({:subscribe, owner, room})
    view |> form("#chat-post", post: %{text: input}) |> render_submit()
    assert_receive {:chat_changed, ^room}, 5_000
    Jidoka.StorageCase.start_chat_runtime!()
    assert_receive {:chat_changed, ^room}, 5_000

    assert {:ok, %{messages: [root, %{id: reply_id, author: %{id: @agent}, text: @reply}]}} =
             Link.chat({:history, owner, room, {:room, []}})

    thread = ~p"/chat/#{room}?#{%{thread: root.id}}"
    refute has_element?(view, "#chat-thread-root")
    assert_push_event(view, "chat:updated", %{room_id: ^room, last_message_id: ^reply_id})
    selector = "#chat-transcript #messages-#{reply_id}"
    assert has_element?(view, selector, @reply)

    view |> element("#chat-operator") |> render_click()
    assert_patch(view, ~p"/chat/dm/operator")
    assert "/chat/room_dm_" <> _ = assert_patch(view)

    view |> element("#approved-agent-chat-#{draft.id}") |> render_click()
    assert_patch(view, path)
    assert {:ok, %{rooms: rooms}} = Jidoka.list_chat_rooms(owner)
    assert Enum.count(rooms, &(&1.direct_agent_id == @agent)) == 1

    {:ok, reopened, _html} = live(conn, path)
    assert has_element?(reopened, row <> "[aria-current=page]")
    assert has_element?(reopened, selector, @reply)

    {:ok, legacy, _html} = live(conn, thread)
    assert has_element?(legacy, "#chat-thread-root", input)
    assert has_element?(legacy, selector, @reply)

    caller = self()

    Mimic.expect(ReqLLM, :generate_text, fn @model, _context, _opts ->
      send(caller, :model_failed)
      {:error, %ReqLLM.Error.API.Request{status: 400}}
    end)

    reopened |> form("#chat-post", post: %{text: "Show a failed reply"}) |> render_submit()
    assert_receive {:chat_changed, ^room}, 5_000
    assert_receive :model_failed, 5_000
    assert_receive {:chat_changed, ^room}, 5_000
    assert {:ok, [%{status: :failed}]} = Jidoka.chat_private_reply_status(owner, room)

    {:ok, reopened, _html} = live(conn, path)

    assert has_element?(
             reopened,
             "#chat-reply-statuses li",
             "Release Notes Reviewer could not reply"
           )

    refute has_element?(reopened, "#chat-thread-root")
  end

  test "denies Operator writes and proposals outside the current private room", %{owner: owner} do
    assert {:ok, %{id: group}} = Link.chat({:create_group, owner, "Build requests"})
    assert {:ok, %{id: dm}} = Link.chat({:open_agent_dm, owner, "operator"})
    fields = %{"id" => @agent, "name" => "Release Reviewer", "prompt" => @prompt}

    assert {:error, %{"code" => "forbidden"}} =
             Link.operator_call(group, "agents.propose_chat", Map.put(fields, "room_id", group))

    assert {:error, %{"code" => "forbidden"}} =
             Link.operator_call(group, "agents.propose_chat", Map.put(fields, "room_id", dm))

    assert {:error, %{"code" => "forbidden"}} =
             Link.operator_call(dm, "agents.create_chat", fields)

    assert {:error, %{"code" => "forbidden"}} =
             Link.operator_call(dm, "agents.activate", %{
               "id" => @agent,
               "definition_version" => 1
             })

    assert {:ok, []} = Jidoka.list_agent_drafts(owner, dm)
  end

  test "the Operator runs an isolated test of a saved Agent and reads its schedules", %{
    owner: owner
  } do
    assert {:ok, %{id: group}} = Link.chat({:create_group, owner, "Build requests"})
    assert {:ok, %{id: dm}} = Link.chat({:open_agent_dm, owner, "operator"})

    assert {:ok, _revision} =
             Jidoka.create_chat_agent(%{
               "id" => @agent,
               "name" => "Release Reviewer",
               "prompt" => @prompt,
               "model" => @model,
               "schedules" => [%{"id" => "daily", "cron" => "0 14 * * *", "prompt" => "Review."}]
             })

    Mimic.expect(ReqLLM, :generate_text, 1, fn @model, context, _opts ->
      response(@model, context, Context.assistant(@reply))
    end)

    Jidoka.StorageCase.start_chat_runtime!()
    start_supervised!(Jidoka.Runtime.test_run_child())
    request = %{"room_id" => dm, "id" => @agent, "input" => @input, "expected" => "Priya"}

    assert {:error, %{"code" => "forbidden"}} =
             Link.operator_call(group, "agents.run_chat_test", Map.put(request, "room_id", group))

    assert {:error, %{"code" => "agent_not_found"}} =
             Link.operator_call(dm, "agents.run_chat_test", Map.put(request, "id", "missing"))

    assert {:ok, %{"test" => %{"id" => run, "agent_id" => @agent, "revision" => 1}}} =
             Link.operator_call(dm, "agents.run_chat_test", request)

    assert {:ok, %{status: :succeeded}} = await_run(owner, run)

    assert {:ok, %{"test" => %{"status" => "succeeded", "output" => @reply}}} =
             Link.operator_call(dm, "agents.chat_tests", %{"room_id" => dm, "run_id" => run})

    assert {:ok, %{"schedules" => schedules}} =
             Link.operator_call(dm, "agents.chat_schedules", %{"room_id" => dm, "id" => @agent})

    assert [
             %{
               "agent_id" => @agent,
               "schedule_id" => "daily",
               "cron" => "0 14 * * *",
               "enabled" => false,
               "next_due" => nil,
               "recent" => []
             }
           ] = schedules

    assert {:error, %{"code" => "forbidden"}} =
             Link.operator_call(group, "agents.chat_schedules", %{"room_id" => group})

    assert {:ok, %{"agent" => %{"fields" => %{"schedules" => [%{"id" => "daily"}]}}}} =
             Link.operator_call(dm, "agents.inspect_chat", %{"room_id" => dm, "query" => @agent})

    assert {:ok, %{"items" => [%{"id" => "agents.propose_chat_revision"} = found]}} =
             Link.operator_call(dm, "catalog.search", %{
               "text" => "failed_run_id",
               "detail" => "summary"
             })

    assert found["arguments"]["fields"] == "object{description,model,name,prompt,schedules}"
  end

  test "approves, tests, repairs, and reruns without leaving Operator Chat", %{
    conn: conn,
    owner: owner
  } do
    caller = self()
    assert {:ok, %{id: room}} = Jidoka.open_agent_chat(owner, "operator")

    build = """
    return assert(call("agents.propose_chat", {
      room_id = current_room, id = "#{@agent}", name = "Release Notes Reviewer", prompt = "#{@prompt}"
    }))
    """

    Mimic.expect(ReqLLM, :stream_text, 6, fn @model, context, _opts ->
      {reason, reply} =
        case List.last(Context.to_list(context)) do
          %{role: :user, content: parts} ->
            text = Enum.map_join(parts, &(&1.text || ""))

            skill =
              if String.contains?(text, "failed test"), do: "improve-agent", else: "build-agent"

            {:tool_calls, tool_message("load-#{skill}", "load_skill", %{name: skill})}

          %{role: :tool, tool_call_id: "load-build-agent"} ->
            {:tool_calls, tool_message("new-agent", "run_lua", %{script: build})}

          %{role: :tool, tool_call_id: "load-improve-agent", metadata: %{tool_output: output}} ->
            assert output["instructions"] =~ "failed_run_id"

            fix = """
            local tests = assert(call("agents.chat_tests", {room_id = current_room}))
            local failed = tests.tests[1]
            assert(failed.status == "failed" and failed.stage == "inference")
            local target = assert(call("agents.inspect_chat", {room_id = current_room, query = failed.agent_id}))
            assert(target.agent.live_revision == 1)
            return assert(call("agents.propose_chat_revision", {
              room_id = current_room, id = target.agent.id, expected_stream_version = target.agent.saved_revision,
              failed_run_id = failed.id, fields = {model = "#{@working_model}"}
            }))
            """

            {:tool_calls, tool_message("fix-agent", "run_lua", %{script: fix})}

          %{role: :tool, tool_call_id: id, metadata: %{tool_output: output}}
          when id in ["new-agent", "fix-agent"] ->
            send(caller, {id, JSON.decode!(output["text"])["draft_id"]})
            {:stop, Context.assistant("Review the Agent proposal.")}
        end

      InferenceStream.reply(@model, context, reason, reply)
    end)

    Mimic.expect(ReqLLM, :generate_text, 2, fn model, context, _opts ->
      assert %{role: :user, content: [%{text: @input}]} = List.last(Context.to_list(context))

      case model do
        @model -> {:error, %ReqLLM.Error.API.Request{status: 400}}
        @working_model -> response(model, context, Context.assistant(@reply))
      end
    end)

    Jidoka.StorageCase.start_chat_runtime!()
    start_supervised!(Jidoka.Runtime.test_run_child())
    {:ok, view, _html} = live_dm(conn)

    view
    |> form("#chat-post", post: %{text: "Create an Agent that reviews release notes."})
    |> render_submit()

    assert_receive {"new-agent", draft}, 5_000
    assert is_binary(draft)
    {:ok, view, _html} = live_dm(conn)
    assert has_element?(view, "#operator-work-toggle-wide .chat-work-count", "1")
    assert has_element?(view, "#operator-work #agent-draft-#{draft}")
    refute has_element?(view, "#chat-transcript #agent-draft-#{draft}")
    view |> element("#operator-work-toggle-narrow") |> render_click()
    assert has_element?(view, "#chat-workspace[data-work-panel=open]")
    view |> element("#approve-agent-draft-#{draft}") |> render_click()
    assert {:ok, %{definition_version: 1}} = Jidoka.activate_agent(@agent, definition_version: 1)
    view |> form("#operator-test-picker", agent: @agent) |> render_submit()
    assert has_element?(view, "#operator-test-form", "Test Release Notes Reviewer")

    view
    |> form("#operator-test-form", test: %{input: @input, expectation: "Priya owns"})
    |> render_submit()

    assert {:ok, %{tests: [%{id: failed}]}} = Jidoka.list_operator_tests(owner, room)

    assert {:ok, %{status: :failed, revision: 1, stage: :inference, input: @input}} =
             await_run(owner, failed)

    {:ok, view, _html} = live_dm(conn)
    assert has_element?(view, "#operator-test-#{failed}[data-status=failed]", "Model request")
    view |> element("#ask-operator-fix-#{failed}") |> render_click()
    assert_receive {"fix-agent", proposal}, 5_000
    assert is_binary(proposal)
    {:ok, view, _html} = live_dm(conn)
    assert has_element?(view, "#agent-draft-#{proposal}", @working_model)
    assert {:ok, [%{definition_version: 1}]} = Jidoka.agent_definition_history(@agent)
    view |> element("#approve-agent-draft-#{proposal}") |> render_click()
    assert has_element?(view, "#operator-saved-revision-#{proposal}", "Saved revision 2")
    assert has_element?(view, "#operator-live-revision-#{proposal}", "Live revision 1")
    view |> element("#operator-rerun-#{proposal}") |> render_click()

    assert {:ok, %{tests: [%{id: rerun}, %{id: ^failed}]}} =
             Jidoka.list_operator_tests(owner, room)

    assert {:ok,
            %{
              status: :succeeded,
              revision: 2,
              input: @input,
              expectation: "Priya owns",
              rerun_of: ^failed
            }} =
             await_run(owner, rerun)

    {:ok, view, _html} = live_dm(conn)
    assert has_element?(view, "#operator-test-#{failed}[data-status=failed]")

    assert has_element?(
             view,
             "#operator-test-#{rerun}[data-status=succeeded] [data-test-field=output]",
             @reply
           )

    view |> element("#operator-test-#{rerun} a", "Open original test") |> render_click()
    failed_card = "operator-test-#{failed}"
    assert_push_event(view, "chat:test-focus", %{id: ^failed_card})

    view |> element("#operator-rerun-#{proposal}", "View rerun result") |> render_click()

    assert {:ok, %{tests: [%{id: ^rerun}, %{id: ^failed}]}} =
             Jidoka.list_operator_tests(owner, room)
  end

  defp run_id(path),
    do: path |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query() |> Map.fetch!("run")

  defp post_and_check_reply(view, owner, room, input, reply) do
    view |> form("#chat-post", post: %{text: input}) |> render_submit()
    assert_receive {:chat_changed, ^room}, 5_000
    assert_receive {:chat_changed, ^room}, 5_000
    assert {:ok, %{messages: messages}} = Link.chat({:history, owner, room, {:room, []}})
    assert %{id: reply_id, author: %{id: @agent}, text: ^reply} = List.last(messages)
    assert_push_event(view, "chat:updated", %{room_id: ^room, last_message_id: ^reply_id})
    assert has_element?(view, "#chat-transcript #messages-#{reply_id}", reply)
  end

  defp await_run(owner, id) do
    for worker <- Task.Supervisor.children(Jidoka.Runtime.TestRuns) do
      ref = Process.monitor(worker)
      assert_receive {:DOWN, ^ref, :process, ^worker, reason}, 5_000
      assert reason in [:normal, :noproc]
    end

    Jidoka.get_agent_test(owner, @agent, id)
  end

  defp tool_message(id, name, args) do
    Context.assistant("", tool_calls: [ToolCall.new(id, name, JSON.encode!(args))])
  end

  defp response(model, context, message) do
    {:ok,
     %ReqLLM.Response{
       id: Jido.Id.uuid7(),
       model: model,
       context: context,
       finish_reason: :stop,
       message: message
     }}
  end
end
