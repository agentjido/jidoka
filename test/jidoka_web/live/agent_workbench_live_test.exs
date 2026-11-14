defmodule JidokaWeb.AgentWorkbenchLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias JidokaWeb.AgentWorkbenchLive.Components
  alias JidokaTest.AgentDocuments

  setup do
    :ok = Jidoka.Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Jidoka.Runtime.reconcile([])
    end)

    :ok
  end

  test "serves the Agent library and builder", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents")

    assert has_element?(view, "#agent-workbench")
    assert has_element?(view, "#agent-library")
    assert has_element?(view, "#new-agent-control[aria-label='New agent']")
    assert has_element?(view, "#agent-profile")
    refute has_element?(view, "#agent-profile a[href='/actions']")
    refute has_element?(view, "#agent-profile a[href='/system']")
    assert has_element?(view, "#agent-operation-runner")
    assert has_element?(view, "#agent-jido.selected")
    assert has_element?(view, "#agent-chat")
    assert has_element?(view, "#lead-agent", "Jido")
    refute has_element?(view, "#agents-empty")

    view |> element("#new-agent-control") |> render_click()
    assert_patch(view, ~p"/agents/new")
    assert has_element?(view, "#bot-builder-form[phx-submit='create-bot']")
    assert has_element?(view, "#bot_definition_id option[value='jidoka/agents/react#1']")
    assert has_element?(view, "#bot_capabilities[multiple]")
    assert has_element?(view, "#create-bot", "Save bot")
    assert has_element?(view, "#agent-document-form[phx-submit='create-agent']")
    assert has_element?(view, "#create-agent", "Validate, create, and enable")
  end

  test "creates a catalog-backed bot and shows durable intent", %{conn: conn} do
    id = "live-bot-#{System.unique_integer([:positive])}"
    {:ok, view, _html} = live(conn, ~p"/agents/new")

    view
    |> form("#bot-builder-form",
      bot: %{
        id: id,
        name: "Live Bot",
        description: "Created by the builder.",
        prompt: "Answer with verified facts.",
        model: "openai:gpt-6.1-sol",
        definition_id: "jidoka/agents/react#1",
        capabilities: ["actions/greet/v1#1"],
        desired_state: "disabled",
        activation: "lazy"
      }
    )
    |> render_submit()

    assert_patch(view, ~p"/agents/#{id}")
    assert has_element?(view, "#agent-#{id}", "Live Bot")
    assert has_element?(view, "#agent-enabled-intent", "Disabled")
    assert has_element?(view, "#agent-activation-intent", "lazy")
    assert has_element?(view, "#agent-provisioning-status", "ready")
  end

  test "shows field-safe bot validation errors", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents/new")

    render_submit(view, "create-bot", %{
      "bot" => %{
        id: "Not valid",
        name: "",
        description: "",
        prompt: "",
        model: "invalid",
        definition_id: "missing/agent",
        capabilities: ["missing/capability"],
        desired_state: "unknown",
        activation: "unknown"
      }
    })

    assert has_element?(view, "#bot-id-error", "lowercase")
    assert has_element?(view, "#bot-name-error", "1 to 200")
    assert has_element?(view, "#bot-prompt-error", "1 to 8000")
    assert has_element?(view, "#bot-model-error", "provider:model")
    assert has_element?(view, "#bot-definition-id-error", "available bot definition")
    assert has_element?(view, "#bot-capabilities-error", "available Catalog capabilities")
    assert has_element?(view, "#bot-desired-state-error", "enabled or disabled")
    assert has_element?(view, "#bot-activation-error", "lazy or eager")
    assert has_element?(view, "#bot-builder-form label[for='bot_id']")
    assert has_element?(view, "#bot-builder-form button[type='submit']")
  end

  test "opens the lead Agent from the Agent index", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents")

    assert page_title(view) == "Jido · Jidoka"
    assert has_element?(view, "#agent-jido.selected")
    assert has_element?(view, "#agent-chat")
  end

  test "rejects an invalid Agent document", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents/new")

    view
    |> form("#agent-document-form", document: %{json: Jason.encode!(%{"id" => "Not Valid"})})
    |> render_submit()

    assert render(view) =~ "Unknown Jidoka Agent document type or version"
  end

  test "renders stored text parts without reasoning or content JSON", %{conn: conn} do
    assert {:ok, session} = Jidoka.Sessions.create("jido")
    refs = %{request_id: "parts-request", run_id: "parts-run"}

    entries =
      [
        Jido.Thread.Entry.new(
          id: "parts-assistant",
          kind: :ai_message,
          refs: refs,
          at: 1,
          payload: %{
            role: :assistant,
            content: [
              %{type: :thinking, text: "private reasoning must stay hidden"},
              %{type: :text, text: "Visible answer."}
            ]
          }
        ),
        Jido.Thread.Entry.new(
          id: "parts-outcome",
          kind: :ai_request_outcome,
          refs: refs,
          at: 2,
          payload: %{status: :completed}
        )
      ]
      |> Enum.map(&Jido.Thread.Entry.encode/1)

    assert {:ok, _session} = Jidoka.Sessions.Store.append(session.id, entries)
    {:ok, view, _html} = live(conn, ~p"/agents/jido")
    assert has_element?(view, "#conversation", "Visible answer.")
    refute has_element?(view, "#conversation", "private reasoning")
    refute has_element?(view, "#conversation", ~s("type"))
  end

  test "renders AI routes as conversations with visible sessions", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents/jido")

    assert page_title(view) == "Jido · Jidoka"
    assert has_element?(view, "#agent-session-menu")
    assert has_element?(view, "#sessions")
    assert has_element?(view, "#agent-message-form-jido[phx-submit='send-message']")
    assert has_element?(view, "textarea[aria-label='Message Jido']")
    refute has_element?(view, "button[aria-label='Add context']")
    assert has_element?(view, "#conversation-empty", "Start a new conversation")
    assert has_element?(view, "#conversation-empty", "Agent definition sets the tools")
    refute has_element?(view, "#conversation-empty", "research, act, or build")
    refute has_element?(view, "#direct-interaction")
    assert has_element?(view, "#agent-workspace-canvas")
    assert has_element?(view, "#workspace-customer-table")

    view |> element("#workspace-tab-data") |> render_click()
    assert has_element?(view, "#workspace-data", "Six example records")

    view |> element("#workspace-tab-versions") |> render_click()
    assert has_element?(view, "#workspace-versions", "Version 2")

    view |> element("#workspace-tab-preview") |> render_click()
    view |> element("#new-workspace-customer") |> render_click()
    assert has_element?(view, "#workspace-customer-form", "Edit Acme Corp")

    view
    |> form("#workspace-customer-form", workspace_customer: %{name: "Acme Corp"})
    |> render_submit()

    assert has_element?(view, "#workspace-customer-table")

    view |> element("#toggle-workspace-maximized") |> render_click()
    assert has_element?(view, ".jidoka-shell-body.canvas-maximized")

    view |> element("#close-workspace") |> render_click()
    refute has_element?(view, "#agent-workspace-canvas")
    assert has_element?(view, "#open-workspace-canvas")

    view |> element("#open-workspace-canvas") |> render_click()
    assert has_element?(view, "#agent-workspace-canvas")

    view |> element("#new-session") |> render_click()

    assert has_element?(view, "#sessions button", "Conversation 2")
    assert has_element?(view, "#sessions button:nth-child(2)")

    {:ok, remounted, _html} = live(conn, ~p"/agents/jido")
    assert has_element?(remounted, "#sessions button", "Conversation 2")
    assert has_element?(remounted, "#sessions button:nth-child(2)")
  end

  test "renders non-AI routes as direct interactions", %{conn: conn} do
    id = "consumer-call-#{System.unique_integer([:positive])}"

    assert {:ok, _agent} =
             Jidoka.create_and_enable_agent(AgentDocuments.greeter(id, "Consumer Agent"))

    {:ok, view, _html} = live(conn, ~p"/agents/#{id}")

    refute has_element?(view, "#sessions")
    assert has_element?(view, "#direct-interaction")
    assert has_element?(view, "#agent-interaction-form-#{id}[phx-submit='run-interaction']")

    view
    |> form("#agent-interaction-form-#{id}", interaction: %{input: "Hello from the UI"})
    |> render_submit()

    assert has_element?(view, "#consumer-response-#{id}", "Hello from the UI")
  end

  test "opens the settings drawer from the compact shell", %{conn: conn} do
    id = "consumer-shell-#{System.unique_integer([:positive])}"
    assert {:ok, _agent} = Jidoka.create_agent(AgentDocuments.greeter(id, "Shell Agent"))

    {:ok, view, _html} = live(conn, ~p"/agents/#{id}")

    assert has_element?(view, "#agent-library")
    assert has_element?(view, "#agent-chat")
    assert has_element?(view, "#agent-inspector[aria-hidden='true']")

    view |> element("#open-agent-settings") |> render_click()
    assert has_element?(view, "#agent-inspector[aria-hidden='false']")

    view |> element("#close-agent-settings") |> render_click()
    assert has_element?(view, "#agent-inspector[aria-hidden='true']")
  end

  test "creates an Agent and gives each view a shareable path", %{conn: conn} do
    id = "live-#{System.unique_integer([:positive])}"
    {:ok, view, _html} = live(conn, ~p"/agents/new")

    view
    |> form("#agent-document-form",
      document: %{json: Jason.encode!(AgentDocuments.greeter(id, "Live Agent"))}
    )
    |> render_submit()

    assert_patch(view, ~p"/agents/#{id}")
    assert has_element?(view, "#agent-#{id}", "Live Agent")
    assert has_element?(view, "#desired-intent")
    assert has_element?(view, "#agent-stream-version-#{id}", "2")
    assert has_element?(view, "#agent-definition-version-#{id}", "1")
    assert has_element?(view, "#definition-history")
    assert has_element?(view, "#agent-event-history")
    assert has_element?(view, "#agent-event-1", "Created")
    assert has_element?(view, "#agent-event-2", "Enabled")
    assert has_element?(view, "#panel-stored[aria-selected='true']")
    assert has_element?(view, "#panel-derived[aria-selected='false']")
    assert has_element?(view, "#panel-runtime[aria-selected='false']")

    view |> element("#panel-derived") |> render_click()
    assert_patch(view, ~p"/agents/#{id}/derived")
    assert has_element?(view, "#panel-stored[aria-selected='false']")
    assert has_element?(view, "#panel-derived[aria-selected='true']")
    assert has_element?(view, "#panel-runtime[aria-selected='false']")
    assert has_element?(view, "#derived-operations")
    assert has_element?(view, "#derived-operation-agent\\.greet", "actions/greet/v1")
    assert has_element?(view, "#derived-agent")

    view |> element("#panel-runtime") |> render_click()
    assert_patch(view, ~p"/agents/#{id}/runtime")
    assert has_element?(view, "#panel-stored[aria-selected='false']")
    assert has_element?(view, "#panel-derived[aria-selected='false']")
    assert has_element?(view, "#panel-runtime[aria-selected='true']")
    assert has_element?(view, "#observed-runtime")
    assert has_element?(view, "#runtime-agent")
  end

  test "runs only a declared Agent operation through its Signal route", %{conn: conn} do
    id = "call-live-#{System.unique_integer([:positive])}"

    assert {:ok, _agent} =
             Jidoka.create_and_enable_agent(AgentDocuments.greeter(id, "Call Agent"))

    {:ok, view, _html} = live(conn, ~p"/agents/#{id}/runtime")

    view
    |> form("#agent-operation-form-#{id}",
      operation: %{
        agent_id: id,
        signal_type: "agent.greet",
        input: Jason.encode!(%{"message" => "Hello from LiveView"})
      }
    )
    |> render_submit()

    assert has_element?(
             view,
             "#agent-response-#{id}",
             "Hello from Call Agent! You said: Hello from LiveView"
           )

    assert has_element?(view, "#runtime-agent", "Hello from LiveView")
    assert has_element?(view, "#agent-boundary-note", "declared operations through Signal routes")
  end

  test "changes durable Agent intent with valid commands", %{conn: conn} do
    id = "commands-#{System.unique_integer([:positive])}"
    assert {:ok, _agent} = Jidoka.create_agent(AgentDocuments.greeter(id, "Command Agent"))

    {:ok, view, _html} = live(conn, ~p"/agents/#{id}")

    assert has_element?(view, "#enable-agent-#{id}")
    assert has_element?(view, "#agent-enabled-intent", "Disabled")

    view
    |> form("#agent-activation-form", intent: %{activation: "eager"})
    |> render_submit()

    assert has_element?(view, "#agent-activation-intent", "eager")
    assert has_element?(view, "#agent-event-2", "Activation changed")

    view |> element("#enable-agent-#{id}") |> render_click()
    assert has_element?(view, "#agent-enabled-intent", "Enabled")
    assert has_element?(view, "#disable-agent-#{id}")
    assert has_element?(view, "#agent-event-3", "Enabled")

    view |> element("#disable-agent-#{id}") |> render_click()
    assert has_element?(view, "#agent-enabled-intent", "Disabled")
    assert has_element?(view, "#agent-event-4", "Disabled")
  end

  test "revises, compares, and restores Agent definitions", %{conn: conn} do
    id = "history-live-#{System.unique_integer([:positive])}"
    original = AgentDocuments.greeter(id, "Original Agent")
    revised = Map.put(original, "description", "Revised definition")

    assert {:ok, _agent} = Jidoka.create_agent(original)
    {:ok, view, _html} = live(conn, ~p"/agents/#{id}")

    view
    |> form("#agent-revision-form",
      revision: %{json: Jason.encode!(revised), state_policy: "reset"}
    )
    |> render_submit()

    assert has_element?(view, "#agent-definition-version-#{id}", "2")
    assert has_element?(view, "#definition-version-2")
    assert has_element?(view, "#agent-event-history", "Definition revised")
    assert has_element?(view, "#agent-event-history", "Definition prepared")

    view |> element("#compare-definition-1") |> render_click()
    assert has_element?(view, "#definition-comparison", "description")
    assert has_element?(view, "#restore-definition-form")

    view
    |> form("#restore-definition-form",
      restore: %{definition_version: "1", state_policy: "reset"}
    )
    |> render_submit()

    assert has_element?(view, "#agent-definition-version-#{id}", "3")
    assert has_element?(view, "#definition-version-3", "Restored from definition v1")
  end

  test "keeps Hibernate and Thaw out of durable Agent history", %{conn: conn} do
    id = "lifecycle-live-#{System.unique_integer([:positive])}"

    assert {:ok, _agent} =
             Jidoka.create_and_enable_agent(AgentDocuments.greeter(id, "Lifecycle Agent"))

    assert {:ok, %{"greetings" => 1}} =
             Jidoka.call(id, "agent.greet", %{"message" => "Start the Agent"})

    assert {:ok, before_events} = Jidoka.agent_event_history(id)
    {:ok, view, _html} = live(conn, ~p"/agents/#{id}/runtime")

    view |> element("#hibernate-agent-#{id}") |> render_click()
    assert has_element?(view, "#agent-runtime-lifecycle-#{id}", "hibernated")
    assert has_element?(view, "#thaw-agent-#{id}")

    view |> element("#thaw-agent-#{id}") |> render_click()
    assert has_element?(view, "#agent-runtime-lifecycle-#{id}", "running")

    assert {:ok, after_events} = Jidoka.agent_event_history(id)
    assert after_events == before_events
    refute Enum.any?(after_events, &(&1.event_type in ["agent.hibernated", "agent.thawed"]))
  end

  test "shows a reset-pending definition under Stored and blocks definition commands", %{
    conn: conn
  } do
    id = "pending-live-#{System.unique_integer([:positive])}"
    original = AgentDocuments.greeter(id, "Pending Live Agent")
    revised = Map.put(original, "description", "Pending definition")

    assert {:ok, %{stored: %{stream_version: 1}}} = Jidoka.create_agent(original)

    assert {:error,
            {:agent_definition_reset_pending,
             %{agent: %{stored: %{definition_status: :reset_pending}}}}} =
             Jidoka.revise_agent(id, revised,
               expected_stream_version: 1,
               state_policy: :reset,
               on_step: fn
                 :after_definition_prepare, ^id -> {:error, :injected_after_definition_prepare}
                 _step, _agent_id -> :ok
               end
             )

    {:ok, view, _html} = live(conn, ~p"/agents/#{id}")

    assert has_element?(view, "#agent-definition-status-#{id}", "reset_pending")
    assert has_element?(view, "#definition-history")
    assert has_element?(view, "#agent-event-history")
    refute has_element?(view, "#submit-agent-revision:not([disabled])")
    refute has_element?(view, "#agent-activation-form")
  end

  test "renders highlighted JSON and Markdown output" do
    json_html =
      render_component(&Components.json_panel/1,
        id: "json-example",
        title: "Example",
        description: "Highlighted document",
        source: "stored",
        json: Jason.encode!(%{"answer" => true}, pretty: true)
      )

    assert json_html =~ "light-dark("
    assert json_html =~ "&quot;answer&quot;"

    markdown_html =
      render_component(&Components.markdown/1,
        content: "**Ready**\n\n```elixir\nIO.puts(\"hello\")\n```\n\n<script>alert('no')</script>"
      )

    assert markdown_html =~ "<strong>Ready</strong>"
    assert markdown_html =~ "language-elixir"
    refute markdown_html =~ "<script>"

    streaming_markdown_html =
      render_component(&Components.markdown/1,
        content: "## Streaming\n\n- First chunk",
        bare: true
      )

    assert streaming_markdown_html =~ ~s(class="jidoka-markdown")
    assert streaming_markdown_html =~ "<h2>Streaming</h2>"
    refute streaming_markdown_html =~ "Agent response"
  end
end
