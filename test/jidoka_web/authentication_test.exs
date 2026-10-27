defmodule JidokaWeb.AuthenticationTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  @moduletag authenticated: false

  test "an unauthenticated LiveView redirects to the profile sign-in path", %{conn: conn} do
    assert {:error, {:redirect, %{to: path}}} = live(conn, ~p"/actors")
    assert path == Jidoka.Authentication.sign_in_path()
  end

  test "the profile sign-in and registration pages are available", %{conn: conn} do
    assert conn
           |> get(Jidoka.Authentication.sign_in_path())
           |> html_response(200) =~ "Sign in"

    assert conn
           |> recycle()
           |> get(Jidoka.Authentication.register_path())
           |> html_response(200) =~ "Register"
  end

  test "an authenticated session can open protected LiveViews", %{conn: conn} do
    conn = JidokaWeb.ConnCase.register_and_log_in_user(conn)

    assert {:ok, _view, html} = live(conn, ~p"/actors")
    assert html =~ "Your agents"
  end
end
