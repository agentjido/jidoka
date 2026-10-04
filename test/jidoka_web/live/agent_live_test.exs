defmodule JidokaWeb.AgentLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  test "shows dynamic Agent presets and the custom form", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents")

    assert has_element?(view, "#agent-library")
    assert has_element?(view, "#create-alice")
    assert has_element?(view, "#create-bob")
    assert has_element?(view, "#create-charlie")
    assert has_element?(view, "#agent-form")
    assert has_element?(view, "#agents-empty")
  end

  test "validates a custom Agent ID before creation", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents")

    view
    |> form("#agent-form", agent: %{id: "Not Valid", name: "Delta"})
    |> render_change()

    assert has_element?(view, "#agent-form .text-error")
  end

  test "creates and calls a sample Agent through the public API", %{conn: conn} do
    id = "live-#{System.unique_integer([:positive])}"
    {:ok, view, _html} = live(conn, ~p"/agents")

    view
    |> form("#agent-form", agent: %{id: id, name: "Live Agent"})
    |> render_submit()

    assert has_element?(view, "#agent-#{id}", "Live Agent")

    view
    |> form("#greet-form-#{id}", greet: %{agent_id: id, message: "Hello from LiveView"})
    |> render_submit()

    assert has_element?(
             view,
             "#response-#{id}",
             "Hello from Live Agent! You said: Hello from LiveView"
           )

    ai_id = "ai-live-#{System.unique_integer([:positive])}"

    view
    |> form("#agent-form",
      agent: %{id: ai_id, name: "AI Live Agent", kind: "assistant"}
    )
    |> render_submit()

    assert has_element?(view, "#agent-#{ai_id}", "AI Live Agent")
    assert has_element?(view, "#greet-#{ai_id}", "Ask")
  end
end
