defmodule JidokaWeb.EmbeddedRoutesTest do
  use ExUnit.Case, async: true
  use Phoenix.Router, helpers: false
  use Mimic

  import JidokaWeb.Routes, only: [jidoka_routes: 2]
  import Plug.Test, only: [conn: 2]

  alias JidokaLink, as: Link
  alias JidokaWeb.{HostAuth, Routes}
  alias Phoenix.LiveView.{Lifecycle, Socket}

  @moduletag :unit
  @behaviour HostAuth
  @owner %{id: "owner"}
  @binding "workspace-binding"
  @host_session %{"subject" => "maintainer"}

  pipeline :browser do
    plug :fetch_session
  end

  scope "/host" do
    jidoka_routes("/workspace", auth: __MODULE__, socket_path: "/host/live")
  end

  @impl HostAuth
  def from_conn(%{assigns: %{host_identity: identity}}), do: identity
  def from_conn(_conn), do: :error

  @impl HostAuth
  def session(_conn), do: %{}

  @impl HostAuth
  def from_session(@host_session), do: {:ok, "host", "maintainer"}
  def from_session(_session), do: :error

  test "mounts the protected Web surfaces and Link transports under the host scope" do
    assert %{
             plug: Phoenix.LiveView.Plug,
             pipe_through: [:browser, :jidoka_browser, :jidoka_setup_complete]
           } = route_info(__MODULE__, "GET", "/host/workspace/chat/operations", "localhost")

    assert %{plug: JidokaWeb.LinkUpgrade, plug_opts: :upgrade} =
             route_info(__MODULE__, "GET", "/host/workspace/link/websocket", "localhost")

    assert %{plug: JidokaLink.MCP, route: "/host/workspace/api/mcp"} =
             route_info(__MODULE__, "POST", "/host/workspace/api/mcp", "localhost")

    assert :error = route_info(__MODULE__, "GET", "/host/workspace/sign-in", "localhost")
    assert :error = route_info(__MODULE__, "GET", "/chat/operations", "localhost")
  end

  test "uses host authentication instead of a standalone sign-in redirect" do
    conn =
      :get
      |> conn("/host/workspace/settings")
      |> Plug.Test.init_test_session(%{})
      |> __MODULE__.call([])

    assert %{status: 403, halted: true, resp_body: "Jidoka access is required."} = conn
    assert Routes.prefix(conn) == "/host/workspace"
    assert Routes.socket_path(conn) == "/host/live"
  end

  test "binds the HTTP request to the owner resolved from the host identity" do
    identity = {:ok, "host", "maintainer"}

    expect(Link, :authentication, fn {:host_owner, "host", "maintainer"} ->
      {:ok, @owner, @binding}
    end)

    conn = conn(:get, "/host/workspace") |> Plug.Conn.assign(:host_identity, identity)
    authorized = HostAuth.call(conn, HostAuth.init(__MODULE__))
    assert %{jidoka_user: @owner, jidoka_binding_id: @binding} = authorized.assigns
    refute authorized.halted
  end

  test "rejects stale embedded events and disconnects a mount after revocation" do
    session = %{"jidoka_host_session" => @host_session, "jidoka_prefix" => "/host/workspace"}

    socket = %Socket{
      transport_pid: self(),
      assigns: %{__changed__: %{}, flash: %{}},
      private: %{lifecycle: %Lifecycle{}, live_temp: %{}}
    }

    assert {:halt, denied} =
             HostAuth.on_mount(
               __MODULE__,
               %{},
               Map.delete(session, "jidoka_host_session"),
               socket
             )

    assert {:redirect, %{to: "/host/workspace"}} = denied.redirected

    expect(Link, :authentication, fn {:host_owner, "host", "maintainer"} ->
      {:ok, @owner, @binding}
    end)

    expect(Link, :watch_host_binding, fn @binding -> :ok end)

    assert {:cont, mounted} = HostAuth.on_mount(__MODULE__, %{}, session, socket)
    assert %{jidoka_user: @owner, jidoka_binding_id: @binding} = mounted.assigns

    expect(Link, :authentication, fn {:host_owner, "host", "maintainer"} ->
      {:ok, @owner, @binding}
    end)

    assert {:cont, ^mounted} = Lifecycle.handle_event("save-dictation-model", %{}, mounted)
    assert {:cont, ^mounted} = Lifecycle.handle_info(:scan_finished, mounted)

    expect(Link, :authentication, fn {:host_owner, "host", "maintainer"} ->
      {:error, :binding_revoked}
    end)

    assert {:halt, blocked} = Lifecycle.handle_event("save-dictation-model", %{}, mounted)
    assert {:redirect, %{to: "/host/workspace"}} = blocked.redirected

    assert {:halt, revoked} = Lifecycle.handle_info(:link_credential_revoked, mounted)
    assert {:redirect, %{to: "/host/workspace"}} = revoked.redirected
  end

  test "serves the packaged images from the mounted path" do
    conn = conn(:get, "/host/workspace/images/logo.svg") |> __MODULE__.call([])
    assert %{status: 200, halted: true} = conn
    assert conn.resp_body =~ "<svg"
  end
end
