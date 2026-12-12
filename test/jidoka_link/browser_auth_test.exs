defmodule JidokaLinkTest.BrowserAuthTest do
  use ExUnit.Case, async: false

  import Mimic, only: [verify_on_exit!: 1]
  import Plug.Conn
  import Plug.Test

  alias AshAuthentication.Jwt
  alias AshAuthentication.Phoenix.StrategyRouter
  alias AshAuthentication.Plug.Helpers
  alias AshAuthentication.Strategy
  alias AshAuthentication.TokenResource.Actions
  alias JidokaLink.BrowserAuth

  import JidokaLinkTest.Helpers

  @moduletag :unit
  @session_key "jidoka_user_token"
  @provider_key "jidoka_provider_link"

  setup :verify_on_exit!

  setup do
    owner =
      struct(BrowserAuth.user_resource(),
        id: "owner",
        node_owner: true,
        email: "owner@example.test"
      )

    %{owner: owner}
  end

  test "denies embedded session failures without deleting host state", %{owner: owner} do
    Mimic.stub(Helpers, :authenticate_resource_from_session, fn
      _, %{"user_token" => "invalid"}, :jidoka, [] -> :invalid
      _, %{"user_token" => "unavailable"}, :jidoka, [] -> {:error, :unavailable}
    end)

    for token <- ["invalid", "unavailable"] do
      conn =
        browser()
        |> put_private(:jidoka_standalone, false)
        |> put_session("user_token", "host-owned")
        |> put_session(@session_key, token)

      loaded = BrowserAuth.call(conn, :load_session)
      assert loaded.assigns.jidoka_user == nil
      assert get_session(loaded) == get_session(conn)
      refute BrowserAuth.live_owner?(%{jidoka_user: owner, jidoka_session_token: token})
    end
  end

  test "loads a valid session, rechecks live owner identity, and accepts legacy sessions only standalone",
       %{owner: owner} do
    user_resource = BrowserAuth.user_resource()

    Mimic.stub(Helpers, :authenticate_resource_from_session, fn
      ^user_resource, %{"user_token" => "current"}, :jidoka, [] -> {:ok, owner}
      ^user_resource, %{"user_token" => "expired"}, :jidoka, [] -> :error
    end)

    standalone = browser() |> put_session("user_token", "current")
    embedded = put_private(standalone, :jidoka_standalone, false)

    assert BrowserAuth.call(standalone, :load_session).assigns.jidoka_user == owner
    assert BrowserAuth.call(embedded, :load_session).assigns.jidoka_user == nil

    expired = put_session(standalone, @session_key, "expired")
    assert BrowserAuth.call(expired, :load_session).assigns.jidoka_user == nil

    assert {:cont, socket} =
             BrowserAuth.on_mount(
               :default,
               %{},
               %{@session_key => "current", "jidoka_prefix" => "/host"},
               %Phoenix.LiveView.Socket{}
             )

    assert %{jidoka_prefix: "/host", jidoka_session_token: "current", jidoka_user: ^owner} =
             socket.assigns

    assert BrowserAuth.live_owner?(socket.assigns)
    refute BrowserAuth.live_owner?(%{socket.assigns | jidoka_session_token: "expired"})
    refute BrowserAuth.live_owner?(%{socket.assigns | jidoka_user: %{owner | id: "other"}})
    refute BrowserAuth.live_owner?(%{})
  end

  test "renews the session on sign-in, revokes on sign-out, and clears only its own keys", %{
    owner: owner
  } do
    Mimic.expect(Actions, :revoke, fn _resource, "current" -> :ok end)
    owner = Ash.Resource.put_metadata(owner, :token, "current")

    embedded =
      browser(false)
      |> put_session("user_token", "host-owned")
      |> put_session(@provider_key, %{provider: "github"})
      |> put_session(:jidoka_return_to, "/rooms")
      |> BrowserAuth.store_in_session(owner)

    assert get_session(embedded, @session_key) == "current"
    assert embedded.private.plug_session_info == :renew

    assert get_session(BrowserAuth.clear_session(embedded)) == %{"user_token" => "host-owned"}
    assert get_session(BrowserAuth.clear_session(browser())) == %{}
  end

  test "only a loopback browser on a loopback listener can request a local sign-in link" do
    Mimic.expect(Jidoka.Accounts, :local_sign_in_link, fn "owner@example.test" ->
      {:ok, "/local-link"}
    end)

    Mimic.expect(Jidoka.Accounts, :local_sign_in_email, fn -> "owner@example.test" end)

    conn = put_private(browser(), :phoenix_endpoint, __MODULE__)
    Process.put(:listeners, ip: {0, 0, 0, 0, 0, 0, 0, 1})
    ipv6 = %{conn | host: "::1", remote_ip: {0, 0, 0, 0, 0, 0, 0, 1}}
    assert BrowserAuth.local_sign_in_link(ipv6, "owner@example.test") == {:ok, "/local-link"}
    assert BrowserAuth.session(ipv6)["jidoka_local_sign_in_email"] == "owner@example.test"

    for conn <- [
          %{conn | host: "remote.example.test"},
          %{conn | remote_ip: {192, 0, 2, 1}},
          put_private(conn, :jidoka_standalone, false)
        ] do
      assert BrowserAuth.local_sign_in_link(conn, "owner@example.test") == :error
      assert BrowserAuth.session(conn)["jidoka_local_sign_in_email"] == nil
    end

    Process.put(:listeners, ip: {0, 0, 0, 0})
    assert BrowserAuth.local_sign_in_link(conn, "owner@example.test") == :error

    Process.delete(:listeners)
    assert BrowserAuth.local_sign_in_link(conn, "owner@example.test") == :error
  end

  test "gates standalone authentication routes on configured providers and mail delivery" do
    put_test_env(:jidoka, :auth_providers, %{github: %{}})
    put_test_env(:jidoka, :auth_mail_delivery, true)
    put_test_env(:jidoka, :auth_origin, nil)
    put_test_env(:jidoka, :owner_email, nil)

    assert BrowserAuth.providers() == ["github"]
    refute BrowserAuth.owner_email_configured?()
    refute BrowserAuth.magic_link?(browser())

    put_test_env(:jidoka, :auth_origin, "https://jidoka.example.test")
    put_test_env(:jidoka, :owner_email, "owner@example.test")

    assert BrowserAuth.owner_email_configured?()
    assert BrowserAuth.magic_link?(browser())
    refute BrowserAuth.magic_link?(browser(false))

    user_resource = BrowserAuth.user_resource()

    Mimic.expect(StrategyRouter, :call, 4, fn conn, opts ->
      assert Keyword.fetch!(opts, :resources) == [user_resource]
      send_resp(conn, 204, "")
    end)

    for path <- [
          "/user/github/request",
          "/user/magic_link/request",
          "/user/password/sign_in",
          "/user/github/callback"
        ] do
      assert BrowserAuth.call(browser(true, path), []).status == 204
    end

    for conn <- [
          browser(false, "/user/github/request"),
          browser(true, "/user/google/request"),
          browser(false, "/user/magic_link/request")
        ] do
      assert %{status: 404, halted: true} = BrowserAuth.call(conn, [])
    end
  end

  test "requests a magic link only for the owner email and does not disclose other accounts", %{
    owner: owner
  } do
    Mimic.expect(Jidoka.Accounts, :provision_owner_for_email, fn "OWNER@example.test" ->
      {:ok, owner}
    end)

    Mimic.expect(Jidoka.Accounts, :provision_owner_for_email, fn "other@example.test" ->
      {:error, :unauthorized}
    end)

    Mimic.expect(Jidoka.Accounts, :owner, 2, fn -> {:ok, owner} end)

    Mimic.expect(Strategy, :action, fn _strategy, :request, %{email: "OWNER@example.test"}, [] ->
      {:ok, :sent}
    end)

    assert BrowserAuth.request_magic_link(" OWNER@example.test ") == {:ok, :sent}
    assert BrowserAuth.request_magic_link("other@example.test") == :ok
  end

  test "links an OAuth callback only to the owner and session that began the request", %{
    owner: owner
  } do
    put_test_env(:jidoka, :auth_providers, %{github: %{}})
    session = browser() |> assign(:jidoka_user, owner) |> put_session(@session_key, "current")

    Mimic.expect(Strategy, :plug, fn _strategy, :request, conn -> send_resp(conn, 302, "") end)
    Mimic.expect(Strategy, :plug, fn _strategy, :request, conn -> conn end)

    assert {:ok, redirect} = BrowserAuth.begin_provider_link(session, "github")
    assert redirect.status == 302
    assert {:error, :provider_request_failed} = BrowserAuth.begin_provider_link(session, "github")
    assert {:error, :provider_request_failed} = BrowserAuth.begin_provider_link(session, "google")

    assert {:error, :provider_request_failed} =
             BrowserAuth.begin_provider_link(browser(), "github")

    request = get_session(redirect, @provider_key)
    callback = %{session | path_info: ~w(user github callback)}

    Mimic.expect(StrategyRouter, :call, 4, fn conn, _opts ->
      assert get_session(conn, @provider_key) == nil
      conn
    end)

    linked = BrowserAuth.call(put_session(callback, @provider_key, request), [])
    assert linked.private.jidoka_provider_link?
    assert Ash.PlugHelpers.get_context(linked)[:jidoka_provider_link_owner] == owner.id

    for {request, token} <- [
          {request, "another-session"},
          {%{request | expires: 0}, "current"},
          {%{request | provider: "google"}, "current"}
        ] do
      conn =
        callback
        |> put_session(@session_key, token)
        |> put_session(@provider_key, request)
        |> BrowserAuth.call([])

      refute conn.private[:jidoka_provider_link?]
    end
  end

  test "reports auth routes and browser password form details for the build profile" do
    assert BrowserAuth.init(:load_session) == :load_session

    assert %{
             auth: "/auth",
             sign_in: "/sign-in",
             sign_out: "/sign-out",
             register: "/register",
             registration?: registration?
           } =
             BrowserAuth.route_paths()

    assert BrowserAuth.local_device_authentication?() == not registration?
    assert JidokaLink.authentication(:local_device?) == not registration?

    assert %{path: "/auth/user/" <> _rest, confirmation?: false} =
             BrowserAuth.password_form(:sign_in)

    assert %{path: "/auth/user/" <> _rest, confirmation?: confirmation?} =
             BrowserAuth.password_form(:register)

    assert is_boolean(confirmation?)

    assert is_list(BrowserAuth.formatted_routes([]))
    assert BrowserAuth.verified_route?([], ["user", "magic_link", "request"])
  end

  test "local owner claim and sign-in issue a session only on a desktop loopback", %{owner: owner} do
    put_test_env(:jidoka, :authentication, %{profile: :desktop})
    conn = browser()
    ip6 = %{conn | remote_ip: {0, 0, 0, 0, 0, 0, 0, 1}}
    remote = %{conn | remote_ip: {192, 0, 2, 1}}

    assert {:error, :local_device_required} =
             BrowserAuth.claim_local_owner(remote, "Owner", "owner@example.test")

    assert {:error, :local_device_required} = BrowserAuth.sign_in_local_owner(remote)

    Mimic.expect(Jidoka, :claim_local_owner, fn "Owner", "owner@example.test" -> {:ok, owner} end)
    Mimic.expect(Jwt, :token_for_user, fn ^owner -> {:ok, "fixture-session", %{}} end)

    assert {:ok, signed_in} = BrowserAuth.claim_local_owner(conn, "Owner", "owner@example.test")

    assert Plug.Conn.get_session(BrowserAuth.store_in_session(conn, signed_in), @session_key) ==
             "fixture-session"

    Mimic.expect(Jidoka.Accounts, :owner, fn -> {:ok, owner} end)
    Mimic.expect(Jwt, :token_for_user, fn ^owner -> {:error, :private_token_error} end)
    assert {:error, :session_token_failed} = BrowserAuth.sign_in_local_owner(ip6)
  end

  def config(:http), do: Process.get(:listeners)
  def config(:https), do: nil

  defp browser(standalone \\ true, path \\ "/sign-in") do
    :get
    |> conn(path)
    |> Map.put(:host, "localhost")
    |> init_test_session(%{})
    |> put_private(:jidoka_standalone, standalone)
  end
end
