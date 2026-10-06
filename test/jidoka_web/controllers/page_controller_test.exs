defmodule JidokaWeb.PageControllerTest do
  use JidokaWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert redirected_to(conn) == ~p"/actors"
  end
end
