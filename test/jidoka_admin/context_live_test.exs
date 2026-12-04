defmodule JidokaAdmin.ContextLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  @moduletag authenticated: false
  @model "openai:gpt-4o-mini"

  setup {JidokaTest.InferenceScannerStub, :setup}

  test "shows the context navigation and read controls without a session", %{conn: conn} do
    assert {:ok, view, _html} = live(conn, ~p"/admin/runtime")
    assert has_element?(view, "#admin-context-heading h1", "Runtime")
    assert has_element?(view, ~s(nav[aria-label="Admin pages"] a[aria-current="page"]), "Runtime")
    assert has_element?(view, "#admin-context-residents-unavailable")
    refute has_element?(view, "main button[phx-click]:not(#admin-context-refresh)")

    for {page, title} <- JidokaAdmin.Contexts.pages() do
      assert has_element?(view, ~s(nav[aria-label="Admin pages"] a[href="/admin/#{page}"]), title)
    end
  end

  test "refreshes linked Overview status", %{conn: conn} do
    assert {:ok, overview, _html} = live(conn, ~p"/admin")
    assert has_element?(overview, "#admin-heading time")
    assert has_element?(overview, "#admin-running-system a[href='/admin/accounts']", "Unclaimed")
    assert has_element?(overview, "#admin-running-system a[href='/admin/runtime']", "Stopped")
    assert has_element?(overview, "#admin-running-system a[href='/admin/system']")
    assert has_element?(overview, "#admin-storage a[href='/admin/agents']")

    assert {:ok, _owner} = register_incomplete_user()
    overview |> element("#admin-refresh") |> render_click()

    assert has_element?(
             overview,
             "#admin-running-system a[href='/admin/accounts']",
             "In progress"
           )
  end

  test "shows stored revisions, room details, and resident status", %{conn: conn} do
    assert {:ok, owner} = register_incomplete_user()

    assert {:ok, %{agent_id: "operator"}} =
             Jidoka.finish_onboarding(owner, "Operator", @model, probe: fn _model -> :ok end)

    assert {:ok, %{definition_version: 2}} =
             Jidoka.configure_operator_model("openai:gpt-5-mini", :medium)

    assert {:ok, %{id: room}} = Jidoka.start_chat_conversation(owner, "operator")

    assert {:ok, _turn} =
             Jidoka.prompt_chat(owner, room, "operator", "Private fixture message", "admin-trace")

    {:ok, agents, _html} = live(conn, ~p"/admin/agents")
    assert has_element?(agents, "#admin-context-capabilities a[href='/admin/capabilities']")
    agents |> element("#admin-context-definitions a", "operator") |> render_click()
    assert_patch(agents, ~p"/admin/agents?#{%{agent: "operator"}}")
    assert has_element?(agents, "#admin-context-revision_history tbody tr:nth-child(2)")

    agents |> form("#admin-compare-revisions", compare: %{from: 2, to: 1}) |> render_submit()
    assert_patch(agents, "/admin/agents?agent=operator&from=2&to=1")

    assert has_element?(
             agents,
             "#admin-context-revision_comparison tbody tr",
             ~r/gpt-5-mini.*gpt-4o-mini.*Changed/s
           )

    {:ok, chat, _html} = live(conn, ~p"/admin/chat")
    assert has_element?(chat, "#admin-context-reply_work tbody tr", ~r/Pending\s*1/)
    chat |> element("#admin-context-rooms a", room) |> render_click()
    assert_patch(chat, ~p"/admin/chat?#{%{room: room}}")
    assert has_element?(chat, "#admin-context-room_details td", "operator")
    assert has_element?(chat, "#admin-context-room_policies tbody tr", ~r/operator\s*Always/)

    assert has_element?(
             chat,
             "#admin-context-room_policies a[href='/admin/agents?agent=operator']"
           )

    refute has_element?(chat, "main", "Private fixture message")

    start_supervised!(Jidoka.Jido)
    assert {:ok, %{definition_version: 2}} = Jidoka.activate_operator(2)
    {:ok, runtime, _html} = live(conn, ~p"/admin/runtime")
    assert has_element?(runtime, "#admin-context-runtime_config td", "jidoka/runtime/v1")
    assert has_element?(runtime, "#admin-context-resident_load tbody tr", ~r/Agents\s*1\s*1/)
    assert has_element?(runtime, "#admin-context-residents tbody tr", ~r/operator.*Active.*Yes/s)

    assert has_element?(
             runtime,
             "#admin-context-residents tbody a[href='/admin/agents?agent=operator']"
           )

    runtime |> element(~s(nav[aria-label="Resident partitions"] a), "Chat") |> render_click()
    assert_patch(runtime, ~p"/admin/runtime?#{%{partition: "chat"}}")
    assert has_element?(runtime, "#admin-context-residents-empty")
    assert has_element?(runtime, "#admin-context-resident_load tbody tr", ~r/Agents\s*1\s*1/)

    agents |> element("#admin-context-refresh") |> render_click()
    assert has_element?(agents, "#admin-context-agent_runtime tr", ~r/Running revision\s*2/)
    assert has_element?(agents, "#admin-context-agent_runtime a", "View resident instance")
  end

  test "shows known settings and omits arbitrary values and account email", %{conn: conn} do
    assert {:ok, owner} = register_incomplete_user()
    assert :ok = Jidoka.Settings.put("onboarding.completed", true)
    assert :ok = Jidoka.Settings.put("updates.automatic_checks", false)
    assert :ok = Jidoka.Settings.put_for_user(owner.id, "onboarding.completed", false)
    assert :ok = Jidoka.Settings.put_for_user(owner.id, "test.value", "hidden fixture data")

    assert {:ok, link} =
             Jidoka.Accounts.issue_link_credential(owner.id, nil, "Admin fixture", "mcp", %{})

    {:ok, accounts, _html} = live(conn, ~p"/admin/accounts")
    assert has_element?(accounts, "#admin-context-owner td", owner.id)

    assert has_element?(
             accounts,
             "#admin-context-owner_access tr",
             ~r/Active Link credentials\s*1/
           )

    refute has_element?(accounts, "main", to_string(owner.email))
    refute has_element?(accounts, "main", link.token)

    {:ok, settings, _html} = live(conn, ~p"/admin/settings")

    assert has_element?(
             settings,
             "#admin-context-effective_settings tr",
             ~r/onboarding.completed\s*Yes\s*No\s*Owner/
           )

    assert has_element?(
             settings,
             "#admin-context-effective_settings tr",
             ~r/test.value.*Text\s*Owner/s
           )

    assert has_element?(
             settings,
             "#admin-context-configuration_sources-rows tr",
             ~r/Automatic upgrade checks\s*No.*System setting/s
           )

    refute has_element?(settings, "main", "hidden fixture data")
  end

  test "shows independent scan and model configuration and updates the scan on refresh", %{
    conn: conn
  } do
    assert {:ok, owner} = register_incomplete_user()

    assert {:ok, _operator} =
             Jidoka.finish_onboarding(owner, "Operator", @model, probe: fn _model -> :ok end)

    assert :ok = Jidoka.Inference.configure_model("admin_test", @model)

    Application.put_env(:jidoka, :inference_scan, %{
      harnesses: [%{id: :admin_fixture, name: "Fixture harness", installed: true, ready: true}],
      local_llms: [%{id: :ollama, ready: true, models: ["fixture:local"]}]
    })

    {:ok, inference, _html} = live(conn, ~p"/admin/inference")
    render_async(inference, 5_000)

    assert has_element?(inference, "#admin-context-scan tr", ~r/Admin Fixture\s*Harness\s*Ready/)
    assert has_element?(inference, "#admin-context-scan tr", ~r/Ollama.*Ready.*1/s)

    assert has_element?(
             inference,
             "#admin-context-local_models tbody tr",
             ~r/Ollama\s*ollama:fixture:local/
           )

    assert has_element?(inference, ~s(#admin-page-sections a[href="#admin-context-local_models"]))

    assert has_element?(
             inference,
             "#admin-context-inference_config tr",
             ~r/Saved Operator model\s*openai:gpt-4o-mini/
           )

    assert has_element?(
             inference,
             "#admin-context-model_aliases tr",
             ~r/admin_test.*gpt-4o-mini/s
           )

    Application.put_env(:jidoka, :inference_scan, %{harnesses: [], local_llms: []})
    inference |> element("#admin-context-refresh") |> render_click()
    render_async(inference, 5_000)
    refute has_element?(inference, "#admin-context-scan tr", ~r/Admin Fixture/)
    assert has_element?(inference, "#admin-context-local_models-empty")

    assert has_element?(
             inference,
             "#admin-context-inference_config tr",
             ~r/Saved Operator model\s*openai:gpt-4o-mini/
           )
  end
end
