defmodule JidokaWeb.AgentWorkbenchLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias JidokaWeb.AgentWorkbenchLive.Components
  alias JidokaTest.AgentDocuments

  test "shows the Agent workbench, Action library, and builder", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents")

    assert has_element?(view, "#agent-workbench")
    assert has_element?(view, "#agent-library")
    assert has_element?(view, "#topology-summary")
    assert has_element?(view, "#operation-runner")
    assert has_element?(view, "#action-library")
    assert has_element?(view, "#document-form")
    assert has_element?(view, "#submit-document")
    assert has_element?(view, "#agents-empty")
  end

  test "rejects an invalid Agent document", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents")

    view
    |> form("#document-form", document: %{json: Jason.encode!(%{"id" => "Not Valid"})})
    |> render_submit()

    assert render(view) =~ "Unknown Jidoka Agent document type or version"
  end

  test "creates, inspects, and calls an Agent", %{conn: conn} do
    id = "live-#{System.unique_integer([:positive])}"
    {:ok, view, _html} = live(conn, ~p"/agents")

    view
    |> form("#document-form",
      document: %{json: Jason.encode!(AgentDocuments.greeter(id, "Live Agent"))}
    )
    |> render_submit()

    assert has_element?(view, "#agent-#{id}", "Live Agent")
    assert has_element?(view, "#stored-definition", id)
    assert has_element?(view, "#panel-derived")
    assert has_element?(view, "#panel-runtime")

    view
    |> form("#operation-form-#{id}",
      operation: %{
        agent_id: id,
        signal_type: "agent.greet",
        input: Jason.encode!(%{"message" => "Hello from LiveView"})
      }
    )
    |> render_submit()

    assert has_element?(
             view,
             "#response-#{id}",
             "Hello from Live Agent! You said: Hello from LiveView"
           )

    view |> element("#panel-derived") |> render_click()
    assert has_element?(view, "#derived-contract", "jidoka.agent.contract")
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
