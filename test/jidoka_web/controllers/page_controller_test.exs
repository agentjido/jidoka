defmodule JidokaWeb.PageControllerTest do
  use JidokaWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert redirected_to(conn) == ~p"/actors"
  end

  @tag authenticated: false
  test "GET / sends a fresh system to onboarding", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert redirected_to(conn) == ~p"/onboarding"
  end
end
