defmodule JidokaWeb.EmbeddedRoutesTest do
  use ExUnit.Case, async: true
  use Phoenix.Router, helpers: false

  import JidokaWeb.Routes, only: [jidoka_routes: 2]
  import Plug.Test, only: [conn: 2]

  alias JidokaWeb.{HostAuth, Routes}

  @moduletag :unit
  @behaviour HostAuth

  pipeline :browser do
    plug :fetch_session
  end

  scope "/host" do
    jidoka_routes("/workspace", auth: __MODULE__, socket_path: "/host/live")
  end

  @impl HostAuth
  def from_conn(_conn), do: :error

  @impl HostAuth
  def session(_conn), do: %{}

  @impl HostAuth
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

  test "serves the packaged images from the mounted path" do
    conn = conn(:get, "/host/workspace/images/logo.svg") |> __MODULE__.call([])
    assert %{status: 200, halted: true} = conn
    assert conn.resp_body =~ "<svg"
  end
end
