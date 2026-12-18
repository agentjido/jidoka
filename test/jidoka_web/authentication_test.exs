defmodule JidokaWeb.AuthenticationTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias AshAuthentication.Phoenix.Plug, as: AuthPlug
  alias JidokaLink.BrowserAuth

  @moduletag authenticated: false

  test "an unauthenticated LiveView redirects to the first-run entry while setup is incomplete",
       %{
         conn: conn
       } do
    assert {:error, {:redirect, %{to: path}}} = live(conn, ~p"/agents")
    assert path == ~p"/"
  end

  test "the first-run entry is public before setup", %{conn: conn} do
    assert {:ok, _view, _html} = live(conn, ~p"/")
  end

  if Jidoka.Authentication.local_device_authentication?() do
    test "the desktop sign-in page uses only the local device", %{conn: conn} do
      sign_in_html =
        conn
        |> get(Jidoka.Authentication.sign_in_path())
        |> html_response(200)

      assert sign_in_html =~ "Sign in"
      assert sign_in_html =~ "jidoka-auth-page"
      assert sign_in_html =~ ~s(id="auth-heading")
      assert sign_in_html =~ ~s(id="local-device-sign-in")
      assert sign_in_html =~ "Continue on this device"
      refute sign_in_html =~ ~s(type="password")
      refute sign_in_html =~ ~s(href="/register")
    end

    test "the local sign-in page does not expose configured development credentials", %{
      conn: conn
    } do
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

      refute html =~ ~s(id="development-sign-in")
      refute html =~ "jidoka local development"
    end

    test "a loopback local claim creates the owner and returns to onboarding", %{conn: conn} do
      conn =
        post(conn, "/auth/local-device/claim", %{
          "owner" => %{"name" => "Local Owner", "email" => "local-owner@example.test"}
        })

      assert redirected_to(conn) == ~p"/"
      assert %Jidoka.Accounts.User{} = conn.assigns.jidoka_user
      assert {:ok, owner} = Jidoka.Accounts.owner()
      assert owner.name == "Local Owner"
      assert to_string(owner.email) == "local-owner@example.test"

      assert {:ok, %{completed?: false, owner_registered?: true, owner?: true}} =
               JidokaLink.onboarding({:status, conn.assigns.jidoka_user})
    end

    test "the local claim rejects a non-loopback request", %{conn: conn} do
      conn = %{conn | remote_ip: {10, 0, 0, 8}}

      conn =
        post(conn, "/auth/local-device/claim", %{
          "owner" => %{"name" => "Remote", "email" => "remote@example.test"}
        })

      assert redirected_to(conn) == ~p"/"
      assert {:ok, nil} = Jidoka.Accounts.owner()
    end

    test "an existing owner can restore a session from the local device", %{conn: conn} do
      {:ok, owner} = JidokaWeb.ConnCase.register_incomplete_user()

      conn = post(conn, "/auth/local-device/sign-in", %{})

      assert redirected_to(conn) == ~p"/"
      assert conn.assigns.jidoka_user.id == owner.id
    end

    test "the password registration endpoint is closed on the local device", %{conn: conn} do
      {:ok, _user} = JidokaWeb.ConnCase.register_incomplete_user()

      strategy = Jidoka.Authentication.strategy()

      conn =
        post(conn, "/auth/user/#{strategy}/register", %{
          "user" => %{
            "email" => "second-owner@example.test",
            "password" => "correct horse battery staple"
          }
        })

      assert redirected_to(conn) == ~p"/"
    end
  else
    test "hosted sign-in requires credentials and refuses a local owner claim", %{conn: conn} do
      page =
        conn
        |> get(Jidoka.Authentication.sign_in_path())
        |> html_response(200)
        |> LazyHTML.from_fragment()

      assert Enum.empty?(LazyHTML.query(page, "#local-device-sign-in"))
      refute Enum.empty?(LazyHTML.query(page, "input[type=password]"))

      denied =
        post(conn, "/auth/local-device/claim", %{
          "owner" => %{"name" => "Owner", "email" => "owner@example.test"}
        })

      assert redirected_to(denied) == ~p"/"
      assert {:ok, nil} = Jidoka.Accounts.owner()
    end

    test "a hosted owner cannot sign in by local device", %{conn: conn} do
      {:ok, _owner} = JidokaWeb.ConnCase.register_incomplete_user()
      denied = post(conn, "/auth/local-device/sign-in", %{})
      assert redirected_to(denied) == ~p"/sign-in"
      refute denied.assigns[:jidoka_user]
    end
  end

  test "an authenticated session can open protected LiveViews", %{conn: conn} do
    conn = JidokaWeb.ConnCase.register_and_log_in_user(conn)

    assert {:ok, view, _html} = live(conn, ~p"/agents")
    assert has_element?(view, "#agent-definitions")
    assert has_element?(view, "#create-blank-definition")
  end

  test "the password strategy reaches the authentication callback through Link", %{conn: conn} do
    %{path: path} = BrowserAuth.password_form(:sign_in)

    conn =
      post(conn, path, %{
        "user" => %{"email" => "missing@example.test", "password" => "invalid-password"}
      })

    assert redirected_to(conn) == ~p"/sign-in"

    assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
             "The email or password is not correct."
  end

  test "a password form POST through Link starts a browser session", %{conn: conn} do
    {:ok, user} = JidokaWeb.ConnCase.register_incomplete_user()
    :ok = JidokaWeb.ConnCase.complete_global_onboarding()
    %{path: path} = BrowserAuth.password_form(:sign_in)

    conn =
      post(conn, path, %{
        "user" => %{
          "email" => to_string(user.email),
          "password" => "correct horse battery staple"
        }
      })

    assert redirected_to(conn) == ~p"/agents"
    assert {:ok, _view, _html} = live(recycle(conn), ~p"/agents")
  end

  test "sign-out requires confirmation and clears the browser session", %{conn: conn} do
    conn = JidokaWeb.ConnCase.register_and_log_in_user(conn)

    assert {:ok, view, _html} = live(conn, ~p"/sign-out")
    assert has_element?(view, "#sign-out-confirm[action='/sign-out']")
    assert has_element?(view, "#sign-out-confirm input[name='_method'][value='delete']")
    assert {:ok, _view, _html} = live(conn, ~p"/agents")

    conn = delete(conn, ~p"/sign-out")

    assert redirected_to(conn) == ~p"/sign-in"
    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(recycle(conn), ~p"/agents")
  end

  test "the sign-in callback sends an incomplete desktop account to the first-run entry", %{
    conn: conn
  } do
    {:ok, user} = JidokaWeb.ConnCase.register_incomplete_user()

    conn =
      conn
      |> init_test_session(%{})
      |> JidokaWeb.AuthController.success(
        {Jidoka.Authentication.strategy(), :sign_in},
        user,
        nil
      )

    assert redirected_to(conn) == ~p"/"
  end

  test "an incomplete owner cannot bypass onboarding", %{conn: conn} do
    {:ok, user} = JidokaWeb.ConnCase.register_incomplete_user()

    conn =
      conn
      |> init_test_session(%{})
      |> AuthPlug.store_in_session(user)

    assert {:error, {:redirect, %{to: path}}} = live(conn, ~p"/agents")
    assert path == ~p"/"
  end
end
