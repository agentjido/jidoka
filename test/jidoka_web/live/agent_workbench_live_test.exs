defmodule JidokaWeb.AgentWorkbenchLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  test "creates and revises a stored definition", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents")

    view
    |> form("#create-blank-definition", definition: %{id: "workbench"})
    |> render_submit()

    assert_patch(view, ~p"/agents/workbench")
    assert has_element?(view, "#agent-definition-document")

    assert {:ok, revision} = Jidoka.get_agent_definition("workbench")
    document = Map.put(revision.document, "name", "Workbench Agent")

    view
    |> form("#agent-definition-document", definition: %{document: Jason.encode!(document)})
    |> render_submit()

    assert_patch(view, ~p"/agents/workbench")

    assert {:ok, %{stream_version: 2, document: ^document}} =
             Jidoka.get_agent_definition("workbench")
  end
end
