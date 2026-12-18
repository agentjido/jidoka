defmodule JidokaWeb.RoutesTest do
  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  alias JidokaLink.BrowserAuth
  alias JidokaWeb.{HostAuth, Layouts, LiveUserAuth, Routes, StaticAssets}

  @moduletag :unit
  @behaviour HostAuth

  @impl HostAuth
  def session(conn), do: %{"account" => conn.assigns.host_account}

  @impl HostAuth
  def from_conn(_conn), do: :error

  @impl HostAuth
  def from_session(_session), do: :error

  test "uses the proxy and mount prefixes without a trailing slash on the entry route" do
    conn =
      %{conn(:get, "/tools/agents/one") | script_name: ["proxy"]}
      |> put_private(:jidoka_mount, "/tools")
      |> put_private(:jidoka_socket_path, "/socket")

    assert Routes.prefix(conn) == "/proxy/tools"
    assert Routes.path(conn, "/") == "/proxy/tools"
    assert JidokaWeb.path(conn, "/") == Routes.path(conn, "/")
    assert JidokaWeb.path(conn, "/agents/one") == Routes.path(conn, "/agents/one")
    assert Routes.path(conn, "/agents/one") == "/proxy/tools/agents/one"
    assert Routes.socket_path(conn) == "/proxy/socket"
    assert Routes.mount_path_info(conn) == ["agents", "one"]

    captured = Routes.call(conn, Routes.init(:capture_mount))
    assert Routes.prefix(%{captured | script_name: []}) == "/proxy/tools"
    assert Routes.path(%{assigns: %{jidoka_prefix: "/tools"}}, "/chat") == "/tools/chat"
  end

  test "preserves unmounted paths and uses the default LiveView socket" do
    conn = conn(:get, "/chat")

    assert Routes.path(conn, "/chat") == "/chat"
    assert Routes.path(%{}, "/") == "/"
    assert Routes.path("/chat?search=run") == "/chat?search=run"
    assert Routes.socket_path(conn) == "/live"
    assert Routes.mount_path_info(conn) == ["chat"]
    assert Routes.static_path("/images/logo.svg") == "/images/logo.svg"
  end

  test "keeps host sessions separate from standalone sessions and prefixes sign-out" do
    conn =
      conn(:get, "/tools/sign-in")
      |> init_test_session(%{})
      |> put_private(:jidoka_mount, "/tools")
      |> assign(:host_account, "owner")

    hook = {LiveUserAuth, :live_user_required}

    assert [
             session: {Routes, :session, [__MODULE__]},
             root_layout: {Layouts, :root},
             on_mount: [{HostAuth, __MODULE__}, ^hook]
           ] = Routes.live_session_opts(hook, __MODULE__)

    assert [on_mount: [BrowserAuth, ^hook]] =
             Keyword.take(Routes.live_session_opts(hook), [:on_mount])

    assert Routes.session(conn, __MODULE__) == %{
             "jidoka_host_session" => %{"account" => "owner"},
             "jidoka_prefix" => "/tools"
           }

    assert %{"jidoka_prefix" => "/tools"} = session = Routes.session(conn, nil)
    refute Map.has_key?(session, "jidoka_host_session")

    assert %{"sign_out_path" => path} = Routes.sign_out_session(conn)

    assert path == "/tools" <> BrowserAuth.route_paths().sign_out
  end

  test "uses the mount prefix for embedded assets and serves only packaged files" do
    conn =
      conn(:get, "/logo.svg")
      |> put_private(:jidoka_mount, "/tools")
      |> put_private(:jidoka_standalone, false)

    assert Routes.asset_path(conn, "/images/unknown.svg") == "/tools/images/unknown.svg"
    opts = StaticAssets.init("images")

    assert %{status: 200, halted: true, resp_body: body} = StaticAssets.call(conn, opts)
    assert body =~ "<svg"

    assert %{status: 404, halted: true, resp_body: ""} =
             StaticAssets.call(conn(:get, "/missing.svg"), opts)
  end
end
