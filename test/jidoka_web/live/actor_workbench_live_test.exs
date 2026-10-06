defmodule JidokaWeb.ActorWorkbenchLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias JidokaWeb.ActorWorkbenchLive.Components
  alias JidokaTest.ActorDocuments

  test "serves only the Actor workbench route", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/actors")

    assert has_element?(view, "#actor-workbench")
    assert has_element?(view, "#actor-library")
    assert has_element?(view, "#topology-summary")
    assert has_element?(view, "#actor-operation-runner")
    assert has_element?(view, "#action-library")
    assert has_element?(view, "#actor-document-form")
    assert has_element?(view, "#actor-document-form[phx-submit='create-actor']")
    assert has_element?(view, "#create-actor", "Validate, save, and start")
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
    assert has_element?(view, "#stored-actor", "version")
    assert has_element?(view, "#stored-actor", "enabled")
    assert has_element?(view, "#stored-actor", "activation")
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
    assert has_element?(view, "#runtime-actor", "materialized")
    assert has_element?(view, "#runtime-actor", "running")
    assert has_element?(view, "#runtime-actor", "Hello from LiveView")
    refute has_element?(view, "#runtime-actor", "enabled")
    refute has_element?(view, "#runtime-actor", "activation")
  end

  test "selects an Actor with the actor query key and stored panel slug", %{conn: conn} do
    id = "selected-#{System.unique_integer([:positive])}"
    assert {:ok, _actor} = Jidoka.save_actor(ActorDocuments.greeter(id, "Selected Actor"))

    {:ok, view, _html} = live(conn, ~p"/actors?#{[actor: id, panel: "stored"]}")

    assert has_element?(view, "#actor-inspector", "Selected Actor")
    assert has_element?(view, "#panel-stored.tab-active")
    assert has_element?(view, "#stored-actor", id)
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
end
