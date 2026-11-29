defmodule JidokaAdmin.DiagnosticsLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  @moduletag authenticated: false
  @model "openai:gpt-4o-mini"

  test "follows a non-Operator Turn through Runtime, Session, lookup, and export", %{conn: conn} do
    Mimic.set_mimic_global()

    Mimic.expect(ReqLLM, :generate_text, fn model, context, _options ->
      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         finish_reason: :stop,
         usage: %{input_tokens: 2, output_tokens: 3, total_tokens: 5},
         message: ReqLLM.Context.assistant("Private fixture reply.")
       }}
    end)

    {:ok, owner} = register_incomplete_user()
    caller = {:human, owner.id}
    agent = "trace-helper"

    document =
      JidokaTest.DefinitionFixtures.document(agent, "Trace helper", %{
        "id" => "fixture/ai-session",
        "vsn" => 1
      })

    assert {:ok, _agent} = Jidoka.create_agent(document)
    Jidoka.StorageCase.start_chat_runtime!()
    assert {:ok, %{id: room}} = Jidoka.start_chat_conversation(caller, agent)
    assert :ok = Jidoka.subscribe_chat(caller, room)

    assert {:ok, turn} =
             Jidoka.prompt_chat(caller, room, agent, "Private fixture prompt.", "trace")

    assert_receive {:chat_changed, ^room}, 5_000
    assert_receive {:chat_changed, ^room}, 5_000
    assert {:ok, %{status: :completed}} = Jidoka.get_chat_turn(caller, room, agent, turn)

    {:ok, view, _html} = live(conn, ~p"/admin/traces?#{%{agent: agent}}")
    view |> element("#admin-turn-rows a", turn) |> render_click()
    assert_patch(view, ~p"/admin/traces?#{%{turn: turn}}")

    for stage <-
          ~w(trigger_recorded prepared agent_ready submitted runtime_result session_saved reply_published ai_model_attempt) do
      assert has_element?(view, ~s(#admin-trace-events li[data-stage="#{stage}"]))
    end

    assert has_element?(
             view,
             "#admin-trace-events [data-stage=ai_model_attempt] dt",
             "Total tokens"
           )

    assert has_element?(view, "#admin-turn-facts a", agent)
    refute has_element?(view, "#admin-page", "Private fixture prompt.")
    refute has_element?(view, "#admin-page", "Private fixture reply.")

    session = "chat-session:" <> turn
    view |> element("#admin-turn-facts a", session) |> render_click()
    assert_patch(view, ~p"/admin/traces?#{%{session: session}}")
    assert has_element?(view, "#admin-session-facts a", agent)

    for {id, kind} <- [{agent, "Agent"}, {room, "Room"}, {session, "Session"}, {turn, "Turn"}] do
      {:ok, finder, _html} = live(conn, ~p"/admin/find")
      finder |> form("#admin-lookup-form", lookup: %{id: id}) |> render_submit()
      assert_patch(finder, ~p"/admin/find?#{%{id: id}}")
      assert has_element?(finder, "#admin-find-results a", "#{kind} · #{id}")
    end

    {:ok, exported, html} = live(conn, ~p"/admin/diagnostics?#{%{turn: turn}}")

    assert has_element?(
             exported,
             "#admin-report-download-form[action='/admin/diagnostics/download']"
           )

    document = LazyHTML.from_document(html)
    [token] = document |> LazyHTML.query("#report_preview") |> LazyHTML.attribute("value")
    preview = document |> LazyHTML.query("#admin-report-json pre") |> LazyHTML.text()

    downloaded =
      post(build_conn(), ~p"/admin/diagnostics/download", %{"report" => %{"preview" => token}})

    assert get_resp_header(downloaded, "content-disposition") == [
             ~s(attachment; filename="jidoka-diagnostics.json")
           ]

    assert get_resp_header(downloaded, "content-type") == ["application/json"]
    json = response(downloaded, 200)
    assert String.trim(preview) == String.trim(json)
    assert %{"trace" => %{"events" => events}} = JSON.decode!(json)
    assert Enum.any?(events, &(&1["stage"] == "ai_model_attempt"))
    refute json =~ turn
    refute json =~ room
    refute json =~ "Private fixture"

    invalid =
      post(build_conn(), ~p"/admin/diagnostics/download", %{
        "report" => %{"preview" => token <> "tampered"}
      })

    assert response(invalid, 400) == "Refresh the diagnostic preview and try again."

    {:ok, storage, _html} = live(conn, ~p"/admin/storage")
    assert has_element?(storage, "#admin-context-migrations-rows tr")
    assert has_element?(storage, "#admin-context-checkpoint_sample-rows td", "Readable")
    assert has_element?(storage, "#admin-context-missing_references-empty")
  end

  test "shows delayed and failed reply work in the inbox", %{conn: conn} do
    {:ok, owner} = register_incomplete_user()

    assert {:ok, _operator} =
             Jidoka.finish_onboarding(owner, "Operator", @model, probe: fn _ -> :ok end)

    assert {:ok, %{id: room}} = Jidoka.start_chat_conversation(owner, "operator")
    assert {:ok, failed} = Jidoka.prompt_chat(owner, room, "operator", "Private", "failed")
    assert {:ok, delayed} = Jidoka.prompt_chat(owner, room, "operator", "Private", "delayed")

    assert {:ok, failed_work} = Jidoka.Chat.reply_work({:get, failed})

    assert {:ok, _saved} =
             Jidoka.Chat.reply_work({:publish, failed_work, {:error, :agent_not_found}})

    assert {:ok, delayed_work} = Jidoka.Chat.reply_work({:get, delayed})
    assert {:ok, _saved} = Jidoka.Chat.reply_work({:defer, delayed_work, :chat_turn_in_progress})

    {:ok, view, _html} = live(conn, ~p"/admin/failures")
    assert has_element?(view, "#turns-#{failed} td", "Agent not found")
    assert has_element?(view, "#turns-#{delayed} td", "Chat turn in progress")
    assert has_element?(view, "#turns-#{delayed} td", ~r/UTC/)
    {:ok, traces, _html} = live(conn, ~p"/admin/traces?#{%{turn: failed}}")
    assert has_element?(traces, "#admin-trace-events [data-stage=failed]")
    {:ok, system, _html} = live(conn, ~p"/admin/system")
    assert has_element?(system, "#admin-context-service_history-rows a", failed)
    assert has_element?(system, "#admin-context-service_history-rows td", "Retry scheduled")
  end

  test "checks real grants without calling the operation or exposing the credential", %{
    conn: conn
  } do
    {:ok, owner} = register_incomplete_user()

    assert {:ok, link} =
             Jidoka.Accounts.issue_link_credential(
               owner.id,
               nil,
               "Fixture Link",
               "link",
               %{"agents.get" => ["does-not-exist"], "chat.rooms.list" => [owner.id]}
             )

    {:ok, view, _html} = live(conn, ~p"/admin/access")
    assert has_element?(view, "#admin-grant-form select option", "Fixture Link · Active")
    refute has_element?(view, "#admin-access-inspector", link.token)

    check_grant(view, link.id, "agents.get", "does-not-exist")
    assert has_element?(view, "#admin-grant-result strong", "Grant allows")
    check_grant(view, link.id, "agents.get", "other")
    assert has_element?(view, "#admin-grant-result strong", "Grant denies")
    check_grant(view, link.id, "chat.rooms.list", "")
    assert has_element?(view, "#admin-grant-result code", owner.id)

    assert :ok = Jidoka.Accounts.revoke_link_credential(owner.id, nil, link.id)
    view |> element("#admin-diagnostics-refresh") |> render_click()
    assert has_element?(view, "#admin-grant-result p", "The credential was revoked.")
  end

  test "reports time-window inference totals and a saved settings source", %{conn: conn} do
    duration = System.convert_time_unit(8, :millisecond, :native)

    Jidoka.Inference.Usage.complete(
      Ecto.UUID.generate(),
      :generate,
      @model,
      :ok,
      %{total_tokens: 5},
      duration
    )

    Jidoka.Inference.Usage.complete(
      Ecto.UUID.generate(),
      :generate,
      @model,
      :error,
      nil,
      duration
    )

    assert :ok = Jidoka.Settings.put("updates.automatic_checks", false)

    {:ok, inference, _html} = live(conn, ~p"/admin/inference")
    inference |> element("#admin-context-inference_trends a", "Last hour") |> render_click()
    assert_patch(inference, ~p"/admin/inference?#{%{window: "1h"}}")

    assert has_element?(
             inference,
             "#admin-context-inference_trends-rows tr",
             ~r/openai.*gpt-4o-mini\s*2\s*1\s*0\s*5\s*1\s*8.0 ms\s*8.0 ms/s
           )

    {:ok, settings, _html} = live(conn, ~p"/admin/settings")

    assert has_element?(
             settings,
             "#admin-context-configuration_sources-rows tr",
             ~r/Automatic upgrade checks\s*No.*System setting/s
           )
  end

  defp check_grant(view, id, operation, target) do
    view
    |> form("#admin-grant-form", grant: %{credential: id, operation: operation, target: target})
    |> render_submit()
  end
end
