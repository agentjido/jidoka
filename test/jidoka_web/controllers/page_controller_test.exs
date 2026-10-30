defmodule JidokaWeb.PageControllerTest do
  use JidokaWeb.ConnCase

  test "GET / sends a completed system to the product", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert redirected_to(conn) == ~p"/agents"
  end

  @tag authenticated: false
  test "GET / shows onboarding on a fresh system", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ ~s(id="onboarding")
  end

  @tag authenticated: false
  test "GET /onboarding redirects to the first-run entry", %{conn: conn} do
    conn = get(conn, ~p"/onboarding")
    assert redirected_to(conn) == ~p"/"
  end
end
