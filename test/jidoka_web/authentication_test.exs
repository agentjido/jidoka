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

    register_html =
      conn
      |> recycle()
      |> get(Jidoka.Authentication.register_path())
      |> html_response(200)

    assert register_html =~ "Continue"
    assert register_html =~ ~s(type="email")
    assert register_html =~ ~s(type="password")

    if Jidoka.Authentication.profile() == :desktop do
      refute register_html =~ "password_confirmation"
    else
      assert register_html =~ "password_confirmation"
    end
  end

  test "an authenticated session can open protected LiveViews", %{conn: conn} do
    conn = JidokaWeb.ConnCase.register_and_log_in_user(conn)

    assert {:ok, _view, html} = live(conn, ~p"/actors")
    assert html =~ "Your agents"
  end

  test "the sign-in callback sends an incomplete desktop account to onboarding", %{conn: conn} do
    {:ok, user} = JidokaWeb.ConnCase.register_incomplete_user()

    conn =
      conn
      |> init_test_session(%{})
      |> JidokaWeb.AuthController.success(
        {Jidoka.Authentication.strategy(), :sign_in},
        user,
        nil
      )

    expected_path =
      if Jidoka.Authentication.profile() == :desktop, do: ~p"/onboarding", else: ~p"/actors"

    assert redirected_to(conn) == expected_path
  end

  test "an incomplete desktop account cannot bypass onboarding", %{conn: conn} do
    {:ok, user} = JidokaWeb.ConnCase.register_incomplete_user()

    conn =
      conn
      |> init_test_session(%{})
      |> AshAuthentication.Phoenix.Plug.store_in_session(user)

    if Jidoka.Authentication.profile() == :desktop do
      assert {:error, {:redirect, %{to: path}}} = live(conn, ~p"/actors")
      assert path == ~p"/onboarding"
    else
      assert {:ok, _view, _html} = live(conn, ~p"/actors")
    end
  end
end
