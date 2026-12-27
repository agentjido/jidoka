defmodule JidokaWeb.AgentWorkbenchLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  test "creates and revises a stored definition", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents")

    view
    |> form("#create-blank-definition", definition: %{id: "workbench"})
    |> render_submit()

    assert_patch(view, ~p"/agents/workbench")
    assert has_element?(view, "#agent-revision-form")

    assert {:ok, revision} = Jidoka.get_agent_definition("workbench")
    document = Map.put(revision.document, "name", "Workbench Agent")

    view |> form("#agent-revision-form", agent: %{name: "Workbench Agent"}) |> render_submit()

    assert_patch(view, ~p"/agents/workbench")
    assert has_element?(view, "#agent-saved-revision", "2")

    assert {:ok, %{stream_version: 2, document: ^document}} =
             Jidoka.get_agent_definition("workbench")

    view |> element("#agent-panel-history") |> render_click()
    assert_patch(view, ~p"/agents/workbench?view=history")

    view
    |> element("#revision-1 button")
    |> render_click()

    assert_patch(view, ~p"/agents/workbench")

    assert {:ok, %{stream_version: 3, document: restored}} =
             Jidoka.get_agent_definition("workbench")

    assert restored == revision.document
  end

  test "shows the version conflict when a definition changes before save", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents")

    view
    |> form("#create-blank-definition", definition: %{id: "workbench"})
    |> render_submit()

    assert_patch(view, ~p"/agents/workbench")

    assert {:ok, %{document: original}} = Jidoka.get_agent_definition("workbench")
    other_save = Map.put(original, "name", "Another edit")
    assert {:ok, _} = Jidoka.revise_agent("workbench", other_save, expected_stream_version: 1)

    view
    |> form("#agent-revision-form", agent: %{name: "Stale edit"})
    |> render_submit()

    assert has_element?(
             view,
             "#agent-revision-conflict",
             "The current revision is 2."
           )

    assert {:ok, %{stream_version: 2, document: ^other_save}} =
             Jidoka.get_agent_definition("workbench")

    assert has_element?(view, ~s(#agent-revision-form input[value="Stale edit"]))
    view |> element("#reload-agent-revision") |> render_click()
    assert_patch(view, ~p"/agents/workbench")
    assert has_element?(view, ~s(#agent-revision-form input[value="Another edit"]))
    refute has_element?(view, "#agent-revision-conflict")

    invalid_name = String.duplicate("A", 201)

    view
    |> form("#agent-revision-form", agent: %{name: invalid_name})
    |> render_submit()

    assert has_element?(view, "#agent-revision-form input[value^=AAAA]")
    assert has_element?(view, "#agent-revision-form", "Use valid text within the field limit.")
    assert {:ok, %{stream_version: 2}} = Jidoka.get_agent_definition("workbench")
    view |> element("#cancel-agent-revision") |> render_click()
    assert_patch(view, ~p"/agents/workbench")
    assert has_element?(view, ~s(#agent-revision-form input[value="Another edit"]))
  end

  test "creates an Agent from a complete definition", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/agents")
    document = JidokaTest.DefinitionFixtures.document("imported-agent", "Imported Agent")

    view
    |> form("#agent-definition-document", definition: %{document: Jason.encode!(document)})
    |> render_submit()

    assert_patch(view, ~p"/agents/imported-agent")
    assert has_element?(view, "#definition-imported-agent", "Imported Agent")
  end
end
