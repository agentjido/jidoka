defmodule JidokaWeb.SystemWorkbenchLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  test "shows read-only Runtime, storage, stream, and projection health", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/system")

    assert has_element?(view, "#system-workbench")
    assert has_element?(view, "#agent-pool-health")
    assert has_element?(view, "#storage-health", "healthy")
    assert has_element?(view, "#event-stream-health", "healthy")
    assert has_element?(view, "#projection-health", "healthy")
    assert has_element?(view, "#administrative-operations", "Risky operations stay separate")
    refute has_element?(view, "#administrative-operations button")

    view |> element("#refresh-system-health") |> render_click()
    assert has_element?(view, "#flash-info", "System health refreshed")
  end
end
