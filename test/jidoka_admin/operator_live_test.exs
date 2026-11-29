defmodule JidokaAdmin.OperatorLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  @moduletag authenticated: false
  @base_model "openai:gpt-4o-mini"
  @other_model "openai:gpt-5-mini"

  setup do
    {:ok, owner} = register_incomplete_user()

    assert {:ok, %{agent_id: "operator"}} =
             Jidoka.finish_onboarding(owner, "Operator", @base_model, probe: fn _ -> :ok end)

    %{owner: owner}
  end

  test "resets the saved definition after checking its revision and can activate it", %{
    conn: conn
  } do
    start_supervised!(Jidoka.Jido)

    assert {:ok, %{definition_version: 2}} =
             Jidoka.configure_operator_model(@other_model, :medium)

    assert {:ok, %{definition_version: 2}} = Jidoka.activate_operator(2)

    {:ok, view, _html} = live(conn, ~p"/admin/operator")
    assert has_element?(view, "#admin-operator-saved-version strong", "2")
    assert has_element?(view, "#admin-operator-version dd code", @base_model)
    assert has_element?(view, "#admin-operator-version dd code", @other_model)

    assert {:ok, %{definition_version: 3}} = Jidoka.configure_operator_model(@other_model, :high)
    view |> element("#admin-reset-operator") |> render_click()
    assert has_element?(view, "#admin-flash-error", "The saved revision changed.")
    assert has_element?(view, "#admin-operator-saved-version strong", "3")

    view |> element("#admin-reset-operator") |> render_click()
    assert has_element?(view, "#admin-operator-saved-version strong", "4")
    assert has_element?(view, "#admin-reset-operator[disabled]")

    assert {:ok,
            %{
              at_base?: true,
              saved: %{
                definition_version: 4,
                model: @base_model,
                restored_from_definition_version: 1
              }
            }} = Jidoka.operator_version()

    assert {:ok, %{definition_version: 2}} = Jidoka.agent_runtime_status("operator")
    view |> element("#admin-activate-operator") |> render_click()
    assert {:ok, %{definition_version: 4}} = Jidoka.agent_runtime_status("operator")
    assert has_element?(view, "#admin-activate-operator[disabled]")
    assert {:ok, [_, _, _, _]} = Jidoka.agent_definition_history("operator")
  end

  test "shows stored model and tool events for the selected Operator session", %{
    conn: conn,
    owner: owner
  } do
    Mimic.set_mimic_global()

    Mimic.expect(ReqLLM, :stream_text, 4, fn model, context, _opts ->
      {reason, message} =
        case List.last(ReqLLM.Context.to_list(context)) do
          %{role: :user} ->
            call =
              ReqLLM.ToolCall.new(
                "trace-tool",
                "run_lua",
                JSON.encode!(%{script: ~s(return "test")})
              )

            {:tool_calls, ReqLLM.Context.assistant("", tool_calls: [call])}

          %{role: :tool} ->
            {:stop, ReqLLM.Context.assistant("Example private reply.")}
        end

      JidokaTest.InferenceStream.reply(model, context, reason, message)
    end)

    {:ok, view, _html} = live(conn, ~p"/admin/operator")
    assert has_element?(view, "#admin-operator-session-empty")

    Jidoka.StorageCase.start_chat_runtime!()
    first = complete_chat(owner, "first")
    second = complete_chat(owner, "second")

    assert {:ok, [%{id: newest}, %{id: older}]} = Jidoka.recent_operator_sessions()
    assert MapSet.new([newest, older]) == MapSet.new([first, second])

    view |> element("#admin-refresh") |> render_click()
    assert has_element?(view, "#admin-operator-session-details dd code", newest)
    assert has_element?(view, "#admin-operator-trace td", "Model attempt")
    assert has_element?(view, "#admin-operator-trace td", "Tool attempt")
    assert has_element?(view, "#admin-operator-trace tr", ~r/Tool attempt.*run_lua.*ok/s)
    assert has_element?(view, "#admin-operator-trace td", "Request outcome")
    refute has_element?(view, "#admin-operator-trace td", "Example private reply.")

    view |> form("#admin-operator-session-select", session: %{id: older}) |> render_change()
    assert_patch(view, ~p"/admin/operator?#{%{session: older}}")
    assert has_element?(view, "#admin-operator-session-details dd code", older)
    refute has_element?(view, "#admin-operator-session-details dd code", newest)

    {:ok, %{entries: entries}} = Jidoka.operator_session_trace(older)
    %{turn_id: turn} = Enum.find(entries, &(&1.kind == "ai_tool_attempt"))
    {:ok, detailed, _html} = live(conn, ~p"/admin/traces?#{%{turn: turn}}")

    assert has_element?(
             detailed,
             "#admin-trace-events [data-stage=ai_tool_attempt] code",
             "run_lua"
           )

    assert has_element?(
             detailed,
             "#admin-trace-events [data-stage=ai_tool_attempt] dt",
             "Call ID"
           )

    assert has_element?(
             detailed,
             "#admin-trace-events [data-stage=ai_tool_attempt] dd",
             "trace-tool"
           )

    refute has_element?(detailed, "#admin-trace-events", ~s(return "test"))
  end

  test "updates the open timeline while a model call is in progress and reloads its events", %{
    conn: conn,
    owner: owner
  } do
    Mimic.set_mimic_global()
    test = self()

    Mimic.expect(ReqLLM, :stream_text, 2, fn model, context, _opts ->
      case List.last(ReqLLM.Context.to_list(context)) do
        %{role: :user} ->
          wait_for_release(test, :first)

          call =
            ReqLLM.ToolCall.new("live-tool", "run_lua", ~s|{"script":"return tostring(17 + 25)"}|)

          message = ReqLLM.Context.assistant("", tool_calls: [call])
          JidokaTest.InferenceStream.reply(model, context, :tool_calls, message)

        %{role: :tool} ->
          wait_for_release(test, :second)
          message = ReqLLM.Context.assistant("42")
          JidokaTest.InferenceStream.reply(model, context, :stop, message)
      end
    end)

    Jidoka.StorageCase.start_chat_runtime!()
    {:ok, view, _html} = live(conn, ~p"/admin/traces?#{%{agent: "operator"}}")
    assert {:ok, %{id: room}} = Jidoka.start_chat_conversation(owner, "operator")
    assert :ok = Jidoka.subscribe_chat(owner, room)

    assert {:ok, turn} =
             Jidoka.prompt_chat(owner, room, "operator", "Run the test tool.", "live-trace")

    assert :ok = Jidoka.Chat.subscribe_turn_events(turn)
    assert_receive {:model_in_progress, :first, worker}, 5_000
    assert has_element?(view, "#turns-#{turn} td[data-state=running]")
    view |> element("#turns-#{turn} a") |> render_click()
    assert_patch(view, ~p"/admin/traces?#{%{turn: turn}}")
    first_call = ~s([data-model-call="1"])
    second_call = ~s([data-model-call="2"])
    assert has_element?(view, "#admin-turn-state", "Running")

    assert has_element?(
             view,
             "#{first_call} > details[data-running][open] > summary",
             @base_model
           )

    assert has_element?(view, "#{first_call} summary [data-call-actions='0']", "0 Actions")
    assert has_element?(view, "#{first_call} [data-stage=model_started]")

    sources = [
      {"trigger_recorded", "Jidoka Chat record · Room Signal type jido.chat.room.message"},
      {"prepared", "Jidoka Chat reply queue"},
      {"agent_ready", "Jidoka Runtime"},
      {"submitted", "Jido Signal submission · jido.ai.request"},
      {"model_started", "Jido telemetry · [:jido, :action]"},
      {"model_request", "Jidoka Inference snapshot"}
    ]

    for {stage, source} <- sources do
      assert has_element?(view, "[data-stage=#{stage}] .jidoka-event-meta > span", source)
    end

    refute has_element?(view, second_call)
    refute has_element?(view, "#admin-trace-events [data-stage=model_finished]")
    refute has_element?(view, "#admin-trace-events", "Run the test tool.")

    view
    |> element("#trace_events-trigger [data-payload-kind=chat_message] summary")
    |> render_click()

    assert has_element?(view, "#trace_events-trigger pre", "Run the test tool.")

    request = "[data-stage=model_request] [data-payload-kind=model_request]"
    view |> element("#{first_call} #{request} summary", "Full model context") |> render_click()
    assert has_element?(view, "#{first_call} #{request} pre", ~r/Run the test tool/)
    assert has_element?(view, "#{first_call} #{request} p", "System")
    send(worker, :release_model)

    assert_receive {:model_in_progress, :second, worker}, 5_000
    assert has_element?(view, "#admin-turn-state", "Running")

    assert has_element?(
             view,
             "#{first_call} > details:not([open]) > summary [data-call-duration]"
           )

    assert has_element?(view, "#{first_call} summary [data-call-actions='1']", "1 Action")

    assert has_element?(
             view,
             "#{second_call} > details[data-running][open] > summary",
             @base_model
           )

    assert has_element?(view, "#{first_call} [data-stage=action_started]", "run_lua")
    assert has_element?(view, "#{first_call} [data-stage=action_finished]", "run_lua")
    assert has_element?(view, "#{first_call} #{request} pre", ~r/Run the test tool/)
    assert has_element?(view, "#{second_call} #{request}")
    refute has_element?(view, "#{second_call} [data-stage=action_started]")
    refute has_element?(view, "#admin-trace-events [data-stage=completed]")
    send(worker, :release_model)

    assert_receive {:chat_changed, ^room}, 5_000
    assert_receive {:chat_changed, ^room}, 5_000
    assert_receive {:chat_trace_changed, ^turn, :completed}, 5_000
    assert has_element?(view, "#admin-turn-state", "Completed")
    assert has_element?(view, "#admin-trace-events [data-stage=completed]")
    refute has_element?(view, "[data-model-call] > details[open]")

    {:ok, reloaded, _html} = live(conn, ~p"/admin/traces?#{%{turn: turn}}")
    assert {:ok, %{events: events}} = JidokaAdmin.Traces.turn(turn)
    assert has_element?(reloaded, "#{first_call} summary [data-call-actions='1']", "1 Action")
    assert has_element?(reloaded, "#{second_call} summary [data-call-actions='0']", "0 Actions")

    for event <- events do
      assert has_element?(view, "#trace_events-#{event.id}")
      assert has_element?(reloaded, "#trace_events-#{event.id}")
    end

    refute has_element?(reloaded, "#admin-trace-events", "return tostring(17 + 25)")
    assert has_element?(reloaded, "#{first_call} #{request} summary", "Full model context")
    assert has_element?(reloaded, "#{first_call} [data-stage=ai_message] strong", "AI response")
    assert has_element?(reloaded, "#{first_call} [data-stage=ai_message] strong", "Action result")
    assert has_element?(reloaded, "#{second_call} [data-stage=ai_message] strong", "AI response")
    refute has_element?(reloaded, "#{second_call} [data-stage=ai_tool_attempt]")

    assert has_element?(
             reloaded,
             "#{first_call} [data-stage=action_finished] .jidoka-event-meta > span",
             "Jido telemetry · [:jido, :ai, :tool]"
           )

    assert has_element?(
             reloaded,
             "#{first_call} [data-stage=ai_tool_attempt] .jidoka-event-meta > span",
             ~r/^Jido Session · Entry \d+ · ai_tool_attempt$/
           )

    assert has_element?(
             reloaded,
             "[data-stage=runtime_result] .jidoka-event-meta > span",
             "Jido Turn result"
           )

    reply = "[data-stage=reply_published] [data-payload-kind=chat_message]"
    reloaded |> element("#{reply} summary") |> render_click()
    assert has_element?(reloaded, "#{reply} pre", "42")

    action = "[data-stage=ai_tool_attempt] [data-payload-kind=action]"
    reloaded |> element("#{first_call} #{action} summary") |> render_click()
    assert has_element?(reloaded, "#{first_call} #{action} pre", ~r/return tostring\(17 \+ 25\)/)
  end

  test "a reply can publish after two failed Actions and no automatic retry", %{
    conn: conn,
    owner: owner
  } do
    Mimic.set_mimic_global()

    Mimic.expect(ReqLLM, :stream_text, 3, fn model, context, _opts ->
      case Enum.count(ReqLLM.Context.to_list(context), &(&1.role == :tool)) do
        2 ->
          JidokaTest.InferenceStream.reply(model, context, :stop, ReqLLM.Context.assistant("95"))

        count ->
          call =
            ReqLLM.ToolCall.new("failed-#{count}", "run_lua", ~s|{"script":"error('fixture')"}|)

          message = ReqLLM.Context.assistant("", tool_calls: [call])
          JidokaTest.InferenceStream.reply(model, context, :tool_calls, message)
      end
    end)

    Jidoka.StorageCase.start_chat_runtime!()
    assert {:ok, %{id: room}} = Jidoka.start_chat_conversation(owner, "operator")
    assert :ok = Jidoka.subscribe_chat(owner, room)

    assert {:ok, turn} =
             Jidoka.prompt_chat(owner, room, "operator", "Run the procedure.", "failure")

    assert_receive {:chat_changed, ^room}, 5_000
    assert_receive {:chat_changed, ^room}, 5_000

    assert {:ok, %{events: events, work: %{session_id: session}}} = JidokaAdmin.Traces.turn(turn)

    assert for(event <- events, event.stage == "action_finished", do: event.status) == [
             "ok",
             "ok"
           ]

    semantic_events? = [:jido, :ai, :tool, :result] in Jido.Telemetry.AI.events()
    statuses = for event <- events, event.stage == "action_result", do: event.status
    assert statuses == if(semantic_events?, do: ["error", "error"], else: [])

    assert for(event <- events, event.stage == "ai_tool_attempt", do: event.status) == [
             "error",
             "error"
           ]

    assert %{details: %{action_errors: 2, tool_cycles: 1, retries: 0}} =
             Enum.find(events, &(&1.stage == "ai_request_outcome"))

    assert Enum.count(events, &(&1.stage in [:reply_published, "reply_published"])) == 1

    assert {:ok, %{status: :completed, reply: %{text: "95"}}} =
             Jidoka.get_chat_turn(owner, room, "operator", turn)

    assert {:ok, [%{status: :error}, %{status: :error}] = calls} =
             Jidoka.Runtime.lua_calls(session, turn)

    assert JidokaTest.OperatorArithmeticProcedure.grade(calls, "95") == :fail

    {:ok, view, _html} = live(conn, ~p"/admin/traces?#{%{turn: turn}}")
    result_stage = if semantic_events?, do: "action_result", else: "ai_tool_attempt"

    for call <- 1..2 do
      prefix = ~s([data-model-call="#{call}"])
      assert has_element?(view, "#{prefix} summary [data-call-actions='1']")
      assert has_element?(view, "#{prefix} [data-stage=#{result_stage}]", "Error")
    end

    assert has_element?(view, "[data-model-call='3'] summary [data-call-actions='0']")
    assert has_element?(view, "[data-stage=runtime_result]", "Turn result received")
    assert has_element?(view, "[data-stage=session_saved]", "Turn Session saved")
    assert has_element?(view, "[data-stage=reply_published]", "Chat reply published")
  end

  defp wait_for_release(test, phase) do
    send(test, {:model_in_progress, phase, self()})

    receive do
      :release_model -> :ok
    after
      5_000 -> raise "Timed out waiting to release the model call"
    end
  end

  defp complete_chat(owner, retry_key) do
    assert {:ok, %{id: room}} = Jidoka.start_chat_conversation(owner, "operator")
    assert :ok = Jidoka.subscribe_chat(owner, room)

    assert {:ok, turn} =
             Jidoka.prompt_chat(owner, room, "operator", "Run the test tool.", retry_key)

    assert_receive {:chat_changed, ^room}, 5_000
    assert_receive {:chat_changed, ^room}, 5_000
    assert {:ok, %{status: :completed}} = Jidoka.get_chat_turn(owner, room, "operator", turn)

    assert {:ok, sessions} = Jidoka.recent_operator_sessions()
    assert [%{id: id}] = Enum.filter(sessions, &(&1.room_id == room))
    id
  end
end
