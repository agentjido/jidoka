defmodule JidokaAdmin.CapabilityLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  @moduletag authenticated: false

  test "shows the catalog and decorative menu icons without a session", %{conn: conn} do
    assert {:ok, view, _html} = live(conn, ~p"/admin/capabilities")
    assert has_element?(view, "#admin-capability-heading h1", "Capability catalog")

    assert has_element?(
             view,
             ~s(nav[aria-label="Admin pages"] a[aria-current="page"]),
             "Capability catalog"
           )

    refute has_element?(
             view,
             ~s|nav[aria-label="Admin pages"] a:not(:has(.jidoka-admin-nav-icon[aria-hidden="true"]))|
           )

    assert has_element?(view, "#admin-capability-entries tr:nth-child(20)")
    assert has_element?(view, "#admin-capability-pagination")

    render_click(view, "page", %{"page" => 2})
    assert_patch(view, ~p"/admin/capabilities?#{%{page: 2}}")
    assert has_element?(view, "#admin-capability-count", ~r/^21–/)
  end

  test "combines filters and opens the exact capability version", %{conn: conn} do
    filters = %{"q" => "versioned-action", "kind" => "action", "readiness" => "ready"}
    assert {:ok, view, _html} = live(conn, ~p"/admin/capabilities")
    view |> form("#admin-capability-filters", catalog: filters) |> render_change()
    assert_patch(view, ~p"/admin/capabilities?#{filters}")
    assert has_element?(view, "#admin-capability-entries tr:only-child")

    view |> element("#admin-capability-entries a") |> render_click()

    assert_patch(
      view,
      ~p"/admin/capabilities?#{Map.merge(filters, %{"id" => "fixture/versioned-action", "vsn" => 1})}"
    )

    assert has_element?(view, "#admin-capability-details code", "fixture/versioned-action")
    assert has_element?(view, "#admin-capability-input pre")
    view |> element("a", "Back to capability catalog") |> render_click()
    assert has_element?(view, "#admin-capability-entries tr:only-child")
    assert has_element?(view, ~s(#catalog_q[value="versioned-action"]))

    view
    |> form("#admin-capability-filters", catalog: Map.put(filters, "readiness", "unavailable"))
    |> render_change()

    assert has_element?(view, "#admin-capability-empty")
  end

  test "shows a missing version and preserves the return filters", %{conn: conn} do
    assert {:ok, view, _html} =
             live(
               conn,
               ~p"/admin/capabilities?#{%{id: "fixture/versioned-action", vsn: 999, kind: "action"}}"
             )

    assert has_element?(view, "#admin-capability-missing")
    view |> element("a", "Back to capability catalog") |> render_click()
    assert_patch(view, ~p"/admin/capabilities?#{%{kind: "action"}}")
  end
end
