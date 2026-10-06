defmodule JidokaWeb.AgentWorkbenchLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias JidokaWeb.AgentWorkbenchLive.Components
  alias JidokaTest.ActorDocuments

  test "shows the Actor workbench, Action library, and builder", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/actors")

    assert has_element?(view, "#agent-workbench")
    assert has_element?(view, "#agent-library")
    assert has_element?(view, "#topology-summary")
    assert has_element?(view, "#operation-runner")
    assert has_element?(view, "#action-library")
    assert has_element?(view, "#document-form")
    assert has_element?(view, "#submit-document")
    assert has_element?(view, "#agents-empty")
  end

  test "rejects an invalid Actor document", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/actors")

    view
    |> form("#document-form", document: %{json: Jason.encode!(%{"id" => "Not Valid"})})
    |> render_submit()

    assert render(view) =~ "Unknown Jidoka Actor document type or version"
  end

  test "creates, inspects, and calls an Actor", %{conn: conn} do
    id = "live-#{System.unique_integer([:positive])}"
    {:ok, view, _html} = live(conn, ~p"/actors")

    view
    |> form("#document-form",
      document: %{json: Jason.encode!(ActorDocuments.greeter(id, "Live Actor"))}
    )
    |> render_submit()

    assert has_element?(view, "#agent-#{id}", "Live Actor")
    assert has_element?(view, "#stored-definition", id)
    assert has_element?(view, "#panel-derived")
    assert has_element?(view, "#panel-runtime")

    view
    |> form("#operation-form-#{id}",
      operation: %{
        agent_id: id,
        signal_type: "actor.greet",
        input: Jason.encode!(%{"message" => "Hello from LiveView"})
      }
    )
    |> render_submit()

    assert has_element?(
             view,
             "#response-#{id}",
             "Hello from Live Actor! You said: Hello from LiveView"
           )

    view |> element("#panel-derived") |> render_click()
    assert has_element?(view, "#derived-contract", "jidoka.actor.contract")
    assert has_element?(view, "#derived-contract", "state_requirements")

    view |> element("#panel-runtime") |> render_click()
    assert has_element?(view, "#runtime-member", "running")
    assert has_element?(view, "#runtime-member", "Hello from LiveView")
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
    assert markdown_html =~ "language-elixir"
    assert markdown_html =~ "light-dark("
    refute markdown_html =~ "<script>"
  end
end
