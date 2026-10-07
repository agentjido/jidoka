defmodule JidokaWeb.ActorWorkbenchLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias JidokaWeb.ActorWorkbenchLive.Components
  alias JidokaTest.ActorDocuments

  @topology_child {Jido.Topology.Runtime, "jidoka"}

  setup do
    reset_root_topology!()
    :ok
  end

  test "serves the Actor library and builder", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/actors")

    assert has_element?(view, "#actor-workbench")
    assert has_element?(view, "#actor-library")
    assert has_element?(view, "#actor-operation-runner")
    assert has_element?(view, "#actor-document-form[phx-submit='create-actor']")
    assert has_element?(view, "#create-actor", "Validate, create, and enable")
    assert has_element?(view, "#actors-empty")
    assert get(conn, "/agents").status == 404
  end

  test "rejects an invalid Actor document", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/actors/new")

    view
    |> form("#actor-document-form", document: %{json: Jason.encode!(%{"id" => "Not Valid"})})
    |> render_submit()

    assert render(view) =~ "Unknown Jidoka Actor document type or version"
  end

  test "creates an Actor and gives each view a shareable path", %{conn: conn} do
    id = "live-#{System.unique_integer([:positive])}"
    {:ok, view, _html} = live(conn, ~p"/actors/new")

    view
    |> form("#actor-document-form",
      document: %{json: Jason.encode!(ActorDocuments.greeter(id, "Live Actor"))}
    )
    |> render_submit()

    assert_patch(view, ~p"/actors/#{id}")
    assert has_element?(view, "#actor-#{id}", "Live Actor")
    assert has_element?(view, "#desired-intent")
    assert has_element?(view, "#actor-stream-version-#{id}", "2")
    assert has_element?(view, "#actor-definition-version-#{id}", "1")
    assert has_element?(view, "#definition-history")
    assert has_element?(view, "#actor-event-history")
    assert has_element?(view, "#actor-event-1", "Created")
    assert has_element?(view, "#actor-event-2", "Enabled")
    assert has_element?(view, "#panel-stored[aria-selected='true']")
    assert has_element?(view, "#panel-derived[aria-selected='false']")
    assert has_element?(view, "#panel-runtime[aria-selected='false']")

    view |> element("#panel-derived") |> render_click()
    assert_patch(view, ~p"/actors/#{id}/derived")
    assert has_element?(view, "#panel-stored[aria-selected='false']")
    assert has_element?(view, "#panel-derived[aria-selected='true']")
    assert has_element?(view, "#panel-runtime[aria-selected='false']")
    assert has_element?(view, "#derived-operations")
    assert has_element?(view, "#derived-operation-actor\\.greet", "actions/greet/v1")
    assert has_element?(view, "#derived-actor")

    view |> element("#panel-runtime") |> render_click()
    assert_patch(view, ~p"/actors/#{id}/runtime")
    assert has_element?(view, "#panel-stored[aria-selected='false']")
    assert has_element?(view, "#panel-derived[aria-selected='false']")
    assert has_element?(view, "#panel-runtime[aria-selected='true']")
    assert has_element?(view, "#observed-runtime")
    assert has_element?(view, "#runtime-actor")
  end

  test "runs only a declared Actor operation through its Signal route", %{conn: conn} do
    id = "call-live-#{System.unique_integer([:positive])}"

    assert {:ok, _actor} =
             Jidoka.create_and_enable_actor(ActorDocuments.greeter(id, "Call Actor"))

    {:ok, view, _html} = live(conn, ~p"/actors/#{id}/runtime")

    view
    |> form("#actor-operation-form-#{id}",
      operation: %{
        actor_id: id,
        signal_type: "actor.greet",
        input: Jason.encode!(%{"message" => "Hello from LiveView"})
      }
    )
    |> render_submit()

    assert has_element?(
             view,
             "#actor-response-#{id}",
             "Hello from Call Actor! You said: Hello from LiveView"
           )

    assert has_element?(view, "#runtime-actor", "Hello from LiveView")
    assert has_element?(view, "#actor-boundary-note", "declared operations through Signal routes")
  end

  test "changes durable Actor intent with valid commands", %{conn: conn} do
    id = "commands-#{System.unique_integer([:positive])}"
    assert {:ok, _actor} = Jidoka.create_actor(ActorDocuments.greeter(id, "Command Actor"))

    {:ok, view, _html} = live(conn, ~p"/actors/#{id}")

    assert has_element?(view, "#enable-actor-#{id}")
    assert has_element?(view, "#actor-enabled-intent", "Disabled")

    view
    |> form("#actor-activation-form", intent: %{activation: "eager"})
    |> render_submit()

    assert has_element?(view, "#actor-activation-intent", "eager")
    assert has_element?(view, "#actor-event-2", "Activation changed")

    view |> element("#enable-actor-#{id}") |> render_click()
    assert has_element?(view, "#actor-enabled-intent", "Enabled")
    assert has_element?(view, "#disable-actor-#{id}")
    assert has_element?(view, "#actor-event-3", "Enabled")

    view |> element("#disable-actor-#{id}") |> render_click()
    assert has_element?(view, "#actor-enabled-intent", "Disabled")
    assert has_element?(view, "#actor-event-4", "Disabled")
  end

  test "revises, compares, and restores Actor definitions", %{conn: conn} do
    id = "history-live-#{System.unique_integer([:positive])}"
    original = ActorDocuments.greeter(id, "Original Actor")
    revised = Map.put(original, "description", "Revised definition")

    assert {:ok, _actor} = Jidoka.create_actor(original)
    {:ok, view, _html} = live(conn, ~p"/actors/#{id}")

    view
    |> form("#actor-revision-form",
      revision: %{json: Jason.encode!(revised), state_policy: "reset"}
    )
    |> render_submit()

    assert has_element?(view, "#actor-definition-version-#{id}", "2")
    assert has_element?(view, "#definition-version-2")
    assert has_element?(view, "#actor-event-history", "Definition revised")
    assert has_element?(view, "#actor-event-history", "Definition prepared")

    view |> element("#compare-definition-1") |> render_click()
    assert has_element?(view, "#definition-comparison", "description")
    assert has_element?(view, "#restore-definition-form")

    view
    |> form("#restore-definition-form",
      restore: %{definition_version: "1", state_policy: "reset"}
    )
    |> render_submit()

    assert has_element?(view, "#actor-definition-version-#{id}", "3")
    assert has_element?(view, "#definition-version-3", "Restored from definition v1")
  end

  test "keeps Hibernate and Thaw out of durable Actor history", %{conn: conn} do
    id = "lifecycle-live-#{System.unique_integer([:positive])}"

    assert {:ok, _actor} =
             Jidoka.create_and_enable_actor(ActorDocuments.greeter(id, "Lifecycle Actor"))

    assert {:ok, %Jido.Agent{}} =
             Jidoka.call(id, "actor.greet", %{"message" => "Start the Actor"})

    assert {:ok, before_events} = Jidoka.actor_event_history(id)
    {:ok, view, _html} = live(conn, ~p"/actors/#{id}/runtime")

    view |> element("#hibernate-actor-#{id}") |> render_click()
    assert has_element?(view, "#actor-runtime-lifecycle-#{id}", "hibernated")
    assert has_element?(view, "#thaw-actor-#{id}")

    view |> element("#thaw-actor-#{id}") |> render_click()
    assert has_element?(view, "#actor-runtime-lifecycle-#{id}", "running")

    assert {:ok, after_events} = Jidoka.actor_event_history(id)
    assert after_events == before_events
    refute Enum.any?(after_events, &(&1.event_type in ["actor.hibernated", "actor.thawed"]))
  end

  test "shows a reset-pending definition under Stored and blocks definition commands", %{
    conn: conn
  } do
    id = "pending-live-#{System.unique_integer([:positive])}"
    original = ActorDocuments.greeter(id, "Pending Live Actor")
    revised = Map.put(original, "description", "Pending definition")

    assert {:ok, %{stored: %{stream_version: 1}}} = Jidoka.create_actor(original)

    assert {:error,
            {:actor_definition_reset_pending,
             %{actor: %{stored: %{definition_status: :reset_pending}}}}} =
             Jidoka.revise_actor(id, revised,
               expected_stream_version: 1,
               state_policy: :reset,
               on_step: fn
                 :after_definition_prepare, ^id -> {:error, :injected_after_definition_prepare}
                 _step, _actor_id -> :ok
               end
             )

    {:ok, view, _html} = live(conn, ~p"/actors/#{id}")

    assert has_element?(view, "#actor-definition-status-#{id}", "reset_pending")
    assert has_element?(view, "#definition-history")
    assert has_element?(view, "#actor-event-history")
    refute has_element?(view, "#submit-actor-revision:not([disabled])")
    refute has_element?(view, "#actor-activation-form")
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
  end

  defp reset_root_topology! do
    stop_root_topology!()
    start_root_topology!()
  end

  defp stop_root_topology! do
    assert :ok = Supervisor.terminate_child(Jidoka.Supervisor, @topology_child)
  end

  defp start_root_topology! do
    assert {:ok, _pid} = Supervisor.restart_child(Jidoka.Supervisor, @topology_child)
  end
end
