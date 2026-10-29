defmodule JidokaWeb.AuthenticationTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  @moduletag authenticated: false

  test "authentication uses neutral public routes" do
    assert Jidoka.Authentication.sign_in_path() == "/sign-in"
    assert Jidoka.Authentication.register_path() == "/register"
    assert Jidoka.Authentication.sign_out_path() == "/sign-out"
    assert Jidoka.Authentication.auth_routes_prefix() == "/auth"
  end

  test "an unauthenticated LiveView redirects to the profile sign-in path", %{conn: conn} do
    assert {:error, {:redirect, %{to: path}}} = live(conn, ~p"/actors")
    assert path == Jidoka.Authentication.sign_in_path()
  end

  test "the profile sign-in and registration pages are available", %{conn: conn} do
    sign_in_html =
      conn
      |> get(Jidoka.Authentication.sign_in_path())
      |> html_response(200)

    assert sign_in_html =~ "Sign in"
    assert sign_in_html =~ "jidoka-auth-page"

    register_html =
      conn
      |> recycle()
      |> get(Jidoka.Authentication.register_path())
      |> html_response(200)

    assert register_html =~ "Continue"
    assert register_html =~ "Create the owner account"
    assert register_html =~ ~s(type="email")
    assert register_html =~ ~s(type="password")

    if Jidoka.Authentication.profile() == :desktop do
      refute register_html =~ "password_confirmation"
    else
      assert register_html =~ "password_confirmation"
    end
  end

  test "the sign-in page shows configured local development credentials", %{conn: conn} do
    previous = Application.get_env(:jidoka, :development_owner_seed)

    Application.put_env(:jidoka, :development_owner_seed,
      email: "owner@jidoka.local",
      password: "jidoka local development"
    )

    on_exit(fn ->
      if previous do
        Application.put_env(:jidoka, :development_owner_seed, previous)
      else
        Application.delete_env(:jidoka, :development_owner_seed)
      end
    end)

    html =
      conn
      |> get(Jidoka.Authentication.sign_in_path())
      |> html_response(200)

    assert html =~ ~s(id="development-sign-in")
    assert html =~ "owner@jidoka.local"
    assert html =~ "jidoka local development"
  end

  test "an authenticated session can open protected LiveViews", %{conn: conn} do
    conn = JidokaWeb.ConnCase.register_and_log_in_user(conn)

    assert {:ok, _view, html} = live(conn, ~p"/actors")
    assert html =~ ~s(id="actor-library")
    assert html =~ ~s(id="new-actor-control")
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
