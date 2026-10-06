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

  test "serves only the Actor workbench route", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/actors")

    assert has_element?(view, "#actor-workbench")
    assert has_element?(view, "#actor-library")
    assert has_element?(view, "#topology-summary")
    assert has_element?(view, "#actor-operation-runner")
    assert has_element?(view, "#action-library")
    assert has_element?(view, "#actor-document-form")
    assert has_element?(view, "#actor-document-form[phx-submit='create-actor']")
    assert has_element?(view, "#create-actor", "Validate, create, and enable")
    assert has_element?(view, "#actors-empty")

    assert get(conn, "/" <> "agents").status == 404
  end

  test "rejects an invalid Actor document", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/actors")

    view
    |> form("#actor-document-form", document: %{json: Jason.encode!(%{"id" => "Not Valid"})})
    |> render_submit()

    assert render(view) =~ "Unknown Jidoka Actor document type or version"
  end

  test "creates, selects, inspects, and calls an Actor with fresh nested views", %{conn: conn} do
    id = "live-#{System.unique_integer([:positive])}"
    {:ok, view, _html} = live(conn, ~p"/actors")

    view
    |> form("#actor-document-form",
      document: %{json: Jason.encode!(ActorDocuments.greeter(id, "Live Actor"))}
    )
    |> render_submit()

    assert_patch(view, ~p"/actors?#{[actor: id, panel: "stored"]}")
    assert has_element?(view, "#actor-#{id}", "Live Actor")
    assert has_element?(view, "#stored-actor", id)
    assert has_element?(view, "#stored-actor", "stream_version")
    assert has_element?(view, "#stored-actor", "definition_version")
    assert has_element?(view, "#stored-actor", "definition_status")
    assert has_element?(view, "#stored-actor", "ready")
    assert has_element?(view, "#actor-stream-version-#{id}", "2")
    assert has_element?(view, "#actor-definition-version-#{id}", "1")
    assert has_element?(view, "#actor-definition-status-#{id}", "ready")
    assert has_element?(view, "#stored-actor", "enabled")
    assert has_element?(view, "#stored-actor", "activation")
    refute has_element?(view, "#definition-history")
    refute has_element?(view, "#restore-definition")
    assert has_element?(view, "#panel-derived")
    assert has_element?(view, "#panel-runtime")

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
             "Hello from Live Actor! You said: Hello from LiveView"
           )

    view |> element("#panel-derived") |> render_click()
    assert_patch(view, ~p"/actors?#{[actor: id, panel: "derived"]}")
    assert has_element?(view, "#derived-actor", "jidoka.actor.contract")
    assert has_element?(view, "#derived-actor", "operations")
    assert has_element?(view, "#derived-actor", "state_requirements")

    view |> element("#panel-runtime") |> render_click()
    assert_patch(view, ~p"/actors?#{[actor: id, panel: "runtime"]}")
    assert has_element?(view, "#runtime-actor", "lifecycle")
    assert has_element?(view, "#runtime-actor", "running")
    assert has_element?(view, "#runtime-actor", "materialized")
    assert has_element?(view, "#runtime-actor", "Hello from LiveView")
    refute has_element?(view, "#runtime-actor", "enabled")
    refute has_element?(view, "#runtime-actor", "activation")
  end

  test "shows reset-pending definition status without history or restore controls", %{conn: conn} do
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

    {:ok, view, _html} = live(conn, ~p"/actors?#{[actor: id, panel: "stored"]}")

    assert has_element?(view, "#stored-actor", "stream_version")
    assert has_element?(view, "#stored-actor", "definition_version")
    assert has_element?(view, "#stored-actor", "definition_status")
    assert has_element?(view, "#stored-actor", "reset_pending")
    assert has_element?(view, "#actor-stream-version-#{id}", "2")
    assert has_element?(view, "#actor-definition-version-#{id}", "2")
    assert has_element?(view, "#actor-definition-status-#{id}", "reset_pending")

    view |> element("#panel-runtime") |> render_click()

    refute has_element?(view, "#hibernate-actor-#{id}")
    refute has_element?(view, "#thaw-actor-#{id}")
    refute has_element?(view, "#definition-history")
    refute has_element?(view, "#restore-definition")
  end

  test "hibernates and thaws the selected Actor and refetches its lifecycle", %{conn: conn} do
    id = "lifecycle-live-#{System.unique_integer([:positive])}"

    assert {:ok, _actor} =
             Jidoka.create_and_enable_actor(ActorDocuments.greeter(id, "Lifecycle Actor"))

    assert {:ok, %Jido.Agent{}} =
             Jidoka.call(id, "actor.greet", %{"message" => "Start the Actor"})

    {:ok, view, _html} = live(conn, ~p"/actors?#{[actor: id, panel: "runtime"]}")

    assert has_element?(view, "#runtime-actor", "running")

    assert has_element?(
             view,
             "#hibernate-actor-#{id}[phx-disable-with='Hibernating…']",
             "Hibernate"
           )

    refute has_element?(view, "#thaw-actor-#{id}")

    view |> element("#hibernate-actor-#{id}") |> render_click()

    assert has_element?(view, "#actor-inspector", id)
    assert has_element?(view, "#runtime-actor", "hibernated")
    refute has_element?(view, "#hibernate-actor-#{id}")
    assert has_element?(view, "#thaw-actor-#{id}[phx-disable-with='Thawing…']", "Thaw")

    view |> element("#thaw-actor-#{id}") |> render_click()

    assert has_element?(view, "#actor-inspector", id)
    assert has_element?(view, "#runtime-actor", "running")
    assert has_element?(view, "#hibernate-actor-#{id}", "Hibernate")
    refute has_element?(view, "#thaw-actor-#{id}")
  end

  test "keeps the Actor selected and reports a lifecycle action failure", %{conn: conn} do
    id = "lifecycle-failure-live-#{System.unique_integer([:positive])}"

    assert {:ok, _actor} =
             Jidoka.create_and_enable_actor(ActorDocuments.greeter(id, "Lifecycle Failure"))

    {:ok, view, _html} = live(conn, ~p"/actors?#{[actor: id, panel: "runtime"]}")
    assert has_element?(view, "#hibernate-actor-#{id}")

    stop_root_topology!()

    try do
      view |> element("#hibernate-actor-#{id}") |> render_click()

      assert has_element?(view, "#actor-inspector", id)
      assert has_element?(view, "#actor-#{id}", "Lifecycle Failure")
      assert has_element?(view, "#actor-runtime-lifecycle-#{id}", "unavailable")
      assert has_element?(view, "#flash-error", "topology_not_running")
    after
      start_root_topology!()
    end
  end

  test "selects the saved Actor and keeps its document after partial create success", %{
    conn: conn
  } do
    id = "partial-live-#{System.unique_integer([:positive])}"

    document =
      id
      |> ActorDocuments.greeter("Partial Live Actor")
      |> Map.put("description", "Partial form marker")

    json = Jason.encode!(document, pretty: true)
    {:ok, view, _html} = live(conn, ~p"/actors")

    stop_root_topology!()

    try do
      view
      |> form("#actor-document-form", document: %{json: json})
      |> render_submit()

      assert_patch(view, ~p"/actors?#{[actor: id, panel: "stored"]}")
      assert has_element?(view, "#actor-#{id}", "Partial Live Actor")
      assert has_element?(view, "#actor-inspector", id)
      assert has_element?(view, "#stored-actor", "enabled")
      assert has_element?(view, "#stored-actor", "true")

      assert render(view) =~
               "Actor #{id} was created and enabled, but Runtime could not materialize it"

      view |> element("#new-actor") |> render_click()
      assert_patch(view, ~p"/actors?#{[actor: "new", panel: "stored"]}")
      assert has_element?(view, "#document_json", "Partial form marker")
    after
      start_root_topology!()
    end
  end

  test "refreshes the selected Actor after an operation error", %{conn: conn} do
    id = "error-refresh-#{System.unique_integer([:positive])}"

    assert {:ok, _actor} =
             Jidoka.create_and_enable_actor(ActorDocuments.greeter(id, "Refresh Actor"))

    {:ok, view, _html} = live(conn, ~p"/actors?#{[actor: id, panel: "runtime"]}")
    refute has_element?(view, "#runtime-actor", "Fresh Runtime state")

    assert {:ok, %Jido.Agent{}} =
             Jidoka.call(id, "actor.greet", %{"message" => "Fresh Runtime state"})

    view
    |> form("#actor-operation-form-#{id}",
      operation: %{
        actor_id: id,
        signal_type: "actor.greet",
        input: Jason.encode!(%{"message" => 42})
      }
    )
    |> render_submit()

    assert has_element?(view, "#runtime-actor", "Fresh Runtime state")
    assert has_element?(view, "#runtime-actor", "greetings")
    assert render(view) =~ "Actor operation failed"
  end

  test "selects an Actor with the actor query key and stored panel slug", %{conn: conn} do
    id = "selected-#{System.unique_integer([:positive])}"
    assert {:ok, _actor} = Jidoka.create_actor(ActorDocuments.greeter(id, "Selected Actor"))

    {:ok, view, _html} = live(conn, ~p"/actors?#{[actor: id, panel: "stored"]}")

    assert has_element?(view, "#actor-inspector", "Selected Actor")
    assert has_element?(view, "#panel-stored.tab-active")
    assert has_element?(view, "#stored-actor", id)
    refute has_element?(view, "#hibernate-actor-#{id}")
    refute has_element?(view, "#thaw-actor-#{id}")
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
    refute json_html =~ "mockup-code"
    refute json_html =~ "data-prefix"

    markdown_html =
      render_component(&Components.markdown/1,
        content: "**Ready**\n\n```elixir\nIO.puts(\"hello\")\n```\n\n<script>alert('no')</script>"
      )

    assert markdown_html =~ "<strong>Ready</strong>"
    assert markdown_html =~ "Actor response"
    assert markdown_html =~ "language-elixir"
    assert markdown_html =~ "light-dark("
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
