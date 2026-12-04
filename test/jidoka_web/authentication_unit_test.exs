defmodule JidokaWeb.AuthenticationUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Phoenix.LiveViewTest, only: [render_component: 2]
  import Plug.Conn
  import Plug.Test, only: [conn: 2, init_test_session: 2]

  alias JidokaLink, as: Link
  alias JidokaLink.BrowserAuth
  alias JidokaWeb.{AuthController, LiveUserAuth, LocalDeviceController, SignInLive}
  alias JidokaWeb.Plugs.{OnboardingGate, RegistrationGate}
  alias Phoenix.LiveView.Socket

  @moduletag :unit
  @owner %{id: "owner"}

  test "authentication uses neutral public routes" do
    assert Jidoka.Authentication.sign_in_path() == "/sign-in"
    assert Jidoka.Authentication.register_path() == "/register"
    assert Jidoka.Authentication.sign_out_path() == "/sign-out"
    assert Jidoka.Authentication.auth_routes_prefix() == "/auth"
  end

  test "the password registration form posts to Link with password confirmation" do
    password_form = %{BrowserAuth.password_form(:register) | confirmation?: true}

    form =
      render_component(&JidokaWeb.SignInLive.render/1, %{
        current_scope: nil,
        development_owner: nil,
        flash: %{},
        form: Phoenix.Component.to_form(%{}, as: :user),
        jidoka_prefix: "",
        live_action: :register,
        local_device?: false,
        magic_link?: false,
        providers: [],
        password_registration?: true,
        password_form: password_form
      })
      |> LazyHTML.from_fragment()
      |> LazyHTML.query_by_id("password-auth")

    assert LazyHTML.attribute(form, "action") == [password_form.path]
    assert LazyHTML.attribute(form, "method") == ["post"]
    assert LazyHTML.attribute(form, "phx-submit") == []
    assert Enum.count(LazyHTML.query(form, "input[name='_csrf_token']")) == 1
    assert Enum.count(LazyHTML.query(form, "input[name='user[password_confirmation]']")) == 1
  end

  test "website sign-in offers only the configured providers and keeps its one-time link" do
    expect(Link, :authentication, 2, fn
      :local_device? -> false
      {:password_form, :sign_in} -> %{path: "/auth/user/password/sign_in", confirmation?: false}
    end)

    expect(BrowserAuth, :magic_link_enabled?, fn -> true end)
    expect(BrowserAuth, :owner_email_configured?, fn -> true end)
    expect(BrowserAuth, :providers, fn -> ["github", "google"] end)

    socket =
      socket()
      |> Phoenix.Component.assign(:jidoka_prefix, "")
      |> Phoenix.LiveView.put_flash(:sign_in_link, "/auth/one-time")

    assert {:ok, socket} = SignInLive.mount(%{}, %{}, socket)
    assert {:noreply, ^socket} = SignInLive.handle_params(%{}, "/sign-in", socket)
    document = render_component(&SignInLive.render/1, socket.assigns) |> LazyHTML.from_fragment()

    assert LazyHTML.attribute(LazyHTML.query_by_id(document, "magic-link-auth"), "action") ==
             ["/auth/user/magic_link/request"]

    assert LazyHTML.attribute(LazyHTML.query_by_id(document, "local-sign-in-link"), "href") ==
             ["/auth/one-time"]

    assert LazyHTML.text(LazyHTML.query(document, "a[href='/auth/user/github']")) =~ "GitHub"
    assert LazyHTML.text(LazyHTML.query(document, "a[href='/auth/user/google']")) =~ "Google"
    assert Enum.empty?(LazyHTML.query(document, "a[href='/register']"))
  end

  test "the mounted sign-in form posts to the local device without workspace credentials" do
    stub(Link, :authentication, fn
      :local_device? -> true
      {:password_form, :sign_in} -> %{path: "/auth/user/password/sign_in", confirmation?: false}
    end)

    assert {:ok, socket} = SignInLive.mount(%{}, %{}, socket())
    document = render_component(&SignInLive.render/1, socket.assigns) |> LazyHTML.from_fragment()

    form = LazyHTML.query_by_id(document, "local-device-sign-in")
    assert LazyHTML.attribute(form, "action") == ["/tools/auth/local-device/sign-in"]
    assert LazyHTML.attribute(form, "method") == ["post"]
    assert Enum.count(LazyHTML.query(form, "input[name='_csrf_token']")) == 1

    assert Enum.empty?(
             LazyHTML.query(document, "#password-auth, #development-sign-in, #magic-link-auth")
           )
  end

  test "the owner can open a protected mount only when setup is complete" do
    stub(Link, :authentication, fn
      {:scope, @owner} -> %{user: @owner}
      {:scope, nil} -> nil
      :sign_in_path -> "/sign-in"
    end)

    expect(Link, :onboarding, fn {:access, :protected, @owner} -> :allow end)
    socket = socket(@owner, "host-binding")
    assert {:cont, mounted} = LiveUserAuth.on_mount(:live_user_required, %{}, %{}, socket)
    assert mounted.assigns.current_scope == %{user: @owner, binding_id: "host-binding"}

    expect(Link, :onboarding, fn {:access, :protected, @owner} -> {:deny, :incomplete} end)

    assert {:halt, %{redirected: {:redirect, %{to: "/tools"}}}} =
             LiveUserAuth.on_mount(:live_user_required, %{}, %{}, socket)

    expect(Link, :onboarding, fn {:access, :protected, nil} -> :allow end)

    assert {:halt, %{redirected: {:redirect, %{to: "/tools/sign-in"}}}} =
             LiveUserAuth.on_mount(:live_user_required, %{}, %{}, socket())

    expect(Link, :onboarding, fn {:access, :protected, nil} -> {:deny, :incomplete} end)

    assert {:halt, %{redirected: {:redirect, %{to: "/tools"}}}} =
             LiveUserAuth.on_mount(:live_user_required, %{}, %{}, socket())
  end

  test "the onboarding plug redirects completed and unauthorized requests to different destinations" do
    request = browser_conn() |> assign(:jidoka_user, @owner)

    assert_raise ArgumentError, ~r/invalid onboarding gate surface/, fn ->
      OnboardingGate.init(surface: :other)
    end

    expect(Link, :onboarding, fn {:access, :onboarding, @owner} -> :allow end)
    assert ^request = OnboardingGate.call(request, OnboardingGate.init(surface: :onboarding))

    expect(Link, :onboarding, 2, fn
      {:access, :onboarding, @owner} -> {:deny, :already_complete}
      {:status, @owner} -> {:ok, %{completed?: true, agent_id: "operator"}}
    end)

    result = OnboardingGate.call(request, :onboarding)
    assert result.halted
    assert get_resp_header(result, "location") == ["/tools/chat/dm/operator"]

    stub(Link, :authentication, fn :sign_in_path -> "/sign-in" end)
    expect(Link, :onboarding, fn {:access, :onboarding, nil} -> {:deny, :owner_required} end)
    denied = OnboardingGate.call(browser_conn(), :onboarding)
    assert denied.halted
    assert get_resp_header(denied, "location") == ["/tools/sign-in"]
  end

  test "local device validation preserves the entry path and gives specific recovery text" do
    params = %{"owner" => %{"name" => "Owner", "email" => "owner@example.test"}}

    for {reason, message} <- [
          invalid_owner_name: "Enter your name.",
          invalid_owner_email: "Enter a valid email address.",
          local_device_required: "Local owner setup is available only on this device.",
          owner_exists: "The local owner already exists."
        ] do
      expect(Link, :authentication, fn
        {:claim_local_owner, {127, 0, 0, 1}, "Owner", "owner@example.test"} -> {:error, reason}
      end)

      conn = LocalDeviceController.claim(browser_conn(), params)
      assert get_resp_header(conn, "location") == ["/tools"]
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == message
    end

    expect(Link, :authentication, fn {:sign_in_local_owner, {127, 0, 0, 1}} -> {:ok, nil} end)
    conn = LocalDeviceController.sign_in(browser_conn(), %{})
    assert get_resp_header(conn, "location") == ["/tools"]

    assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
             "Finish local setup before you sign in."
  end

  test "an expired sign-in link and an unlinked provider return to the mounted sign-in page" do
    stub(Link, :authentication, fn :sign_in_path -> "/sign-in" end)
    expired = AuthController.failure(browser_conn(), {:magic_link, :sign_in}, :expired)
    assert get_resp_header(expired, "location") == ["/tools/sign-in"]
    assert Phoenix.Flash.get(expired.assigns.flash, :error) =~ "expired"

    conn = browser_conn() |> put_private(:jidoka_provider_link?, true)
    failed = AuthController.failure(conn, {:github, :sign_in}, :failed)
    assert get_resp_header(failed, "location") == ["/tools/settings"]
    assert Phoenix.Flash.get(failed.assigns.flash, :error) =~ "Link the account in Settings"
  end

  test "blocks GET and POST registration after the owner email is configured" do
    opts = RegistrationGate.init([])
    unrelated = request(:post, "/tools/auth/user/password/sign_in")
    assert ^unrelated = RegistrationGate.call(unrelated, opts)

    unsupported = request(:put, "/tools/register")
    assert ^unsupported = RegistrationGate.call(unsupported, opts)

    expect(BrowserAuth, :owner_email_configured?, 2, fn -> true end)

    for request <- [
          request(:get, "/tools/register"),
          request(:post, "/tools/auth/user/password/register")
        ] do
      result = RegistrationGate.call(request, opts)
      assert result.halted
      assert get_resp_header(result, "location") == ["/tools/sign-in"]
    end
  end

  test "sign-in and linking failures keep the browser in the appropriate flow" do
    stub(Link, :authentication, fn
      :sign_in_path -> "/sign-in"
      :register_path -> "/register"
    end)

    for {activity, path, message} <- [
          {{:password, :register}, "/tools/register", "Could not create the owner account"},
          {{:password, :sign_in}, "/tools/sign-in", "The email or password is not correct"},
          {{:google, :callback}, "/tools/sign-in", "Could not sign in with this provider"}
        ] do
      result = AuthController.failure(browser_conn(), activity, :failed)
      assert get_resp_header(result, "location") == [path]
      assert Phoenix.Flash.get(result.assigns.flash, :error) =~ message
    end

    result = AuthController.link_provider(browser_conn(), %{"provider" => "google"})
    assert get_resp_header(result, "location") == ["/tools/settings"]
    assert Phoenix.Flash.get(result.assigns.flash, :error) == "Could not start provider linking."

    request = browser_conn() |> put_private(:jidoka_provider_link?, true)
    linked = AuthController.success(request, {:github, :callback}, @owner, nil)
    assert get_resp_header(linked, "location") == ["/tools/settings"]
    assert Phoenix.Flash.get(linked.assigns.flash, :info) == "Sign-in provider linked."
  end

  test "sign-out clears temporary sign-in state and redirects to the mounted sign-in page" do
    expect(Link, :authentication, fn :sign_in_path -> "/sign-in" end)

    request =
      browser_conn()
      |> put_session(:jidoka_return_to, "/tools/settings")
      |> put_session("jidoka_provider_link", %{provider: "github"})

    result = AuthController.sign_out(request, %{})
    assert get_resp_header(result, "location") == ["/tools/sign-in"]
    assert get_session(result) == %{}
  end

  test "only an enabled entry point accepts a sign-in link request" do
    request = browser_conn()
    result = AuthController.request_magic_link(request, %{"user" => %{"email" => "owner@local"}})
    assert {result.status, result.resp_body} == {404, ""}

    expect(BrowserAuth, :magic_link?, 2, fn ^request -> true end)
    expect(Link, :onboarding, fn {:access, :onboarding, nil} -> :allow end)

    result = AuthController.request_magic_link(request, %{"user" => %{"email" => ""}})
    assert get_resp_header(result, "location") == ["/tools"]
    assert Phoenix.Flash.get(result.assigns.flash, :info) =~ "If this is the owner email"
    assert Phoenix.Flash.get(result.assigns.flash, :sign_in_link) == nil

    expect(Link, :onboarding, fn {:access, :onboarding, nil} -> {:deny, :already_complete} end)
    expect(Link, :authentication, fn :sign_in_path -> "/sign-in" end)
    expect(BrowserAuth, :request_magic_link, fn "owner@example.test" -> :ok end)

    expect(BrowserAuth, :local_sign_in_link, fn ^request, "owner@example.test" ->
      {:ok, "/auth/one-time"}
    end)

    result =
      AuthController.request_magic_link(request, %{"user" => %{"email" => "owner@example.test"}})

    assert get_resp_header(result, "location") == ["/tools/sign-in"]
    assert Phoenix.Flash.get(result.assigns.flash, :sign_in_link) == "/auth/one-time"
  end

  test "uses return paths only within the mounted application after sign-in" do
    user = Map.put(@owner, :__metadata__, %{token: "session-token"})
    stub(Link, :authentication, fn {:scope, ^user} -> %{user: user} end)

    expect(Link, :onboarding, fn {:access, :protected, ^user} -> :allow end)
    request = browser_conn() |> put_session(:jidoka_return_to, "/tools/settings")

    signed_in = AuthController.success(request, {:password, :sign_in}, user, nil)
    assert get_resp_header(signed_in, "location") == ["/tools/settings"]
    assert get_session(signed_in, :jidoka_return_to) == nil
    assert signed_in.assigns.jidoka_user == user
    assert BrowserAuth.session(signed_in)["jidoka_user_token"] == "session-token"

    expect(Link, :onboarding, 2, fn
      {:access, :protected, ^user} -> :allow
      {:status, ^user} -> {:ok, %{completed?: true}}
    end)

    request = browser_conn() |> put_session(:jidoka_return_to, "/toolshed")
    signed_in = AuthController.success(request, {:password, :sign_in}, user, nil)
    assert get_resp_header(signed_in, "location") == ["/tools/agents"]

    expect(Link, :onboarding, fn {:access, :protected, ^user} -> {:deny, :incomplete} end)
    signed_in = AuthController.success(browser_conn(), {:password, :sign_in}, user, nil)
    assert get_resp_header(signed_in, "location") == ["/tools"]
  end

  test "a host-bound owner with completed setup is redirected away from the sign-in mount" do
    expect(Link, :authentication, fn {:scope, @owner} -> %{user: @owner} end)

    expect(Link, :onboarding, fn {:status, @owner} ->
      {:ok, %{completed?: true, agent_id: "operator"}}
    end)

    assert {:halt, %{redirected: {:redirect, %{to: "/tools/chat/dm/operator"}}}} =
             LiveUserAuth.on_mount(:live_no_user, %{}, %{}, socket(@owner, "host-binding"))

    expect(Link, :authentication, fn {:scope, @owner} -> %{user: @owner} end)

    assert {:cont, mounted} =
             LiveUserAuth.on_mount(:live_optional_user, %{}, %{}, socket(@owner, "host-binding"))

    assert mounted.assigns.current_scope == %{user: @owner, binding_id: "host-binding"}
  end

  defp browser_conn, do: request(:get, "/tools")

  defp request(method, path) do
    conn(method, path)
    |> init_test_session(%{})
    |> put_private(:jidoka_mount, "/tools")
    |> Phoenix.Controller.fetch_flash([])
  end

  defp socket(user \\ nil, binding \\ nil) do
    %Socket{
      private: %{live_temp: %{}},
      assigns: %{
        __changed__: %{},
        flash: %{},
        jidoka_prefix: "/tools",
        live_action: :sign_in,
        jidoka_user: user,
        current_scope: nil,
        jidoka_binding_id: binding
      }
    }
  end
end
