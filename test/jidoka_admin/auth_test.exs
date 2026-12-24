defmodule JidokaAdmin.AuthTest do
  use ExUnit.Case, async: true

  alias JidokaAdmin.{Auth, Routes, TracePayload}
  alias Phoenix.LiveView.{Lifecycle, Socket}

  @moduletag :unit
  @behaviour Auth

  @impl true
  def authorize(conn), do: Plug.Conn.halt(conn)
  @impl true
  def session(_conn), do: %{"ref" => "opaque"}
  @impl true
  def authorized?(%{"ref" => "opaque"}), do: Process.get(:authorized, false)

  test "the host controls access and the path includes the script name" do
    conn =
      Plug.Test.conn(:get, "/admin")
      |> Plug.Conn.put_private(:jidoka_mount, "/admin")
      |> Plug.Conn.put_private(:jidoka_admin_studio, false)

    assert Auth.call(conn, Auth.init(__MODULE__)).halted
    assert Auth.call(conn, :standalone_development) == conn
    session = Auth.session(%{conn | script_name: ["host"]}, __MODULE__)
    assert session["admin_host"] == %{"ref" => "opaque"}

    assert {:halt, %{redirected: {:redirect, %{to: "/"}}}} =
             Auth.on_mount(__MODULE__, %{}, session, socket())

    Process.put(:authorized, true)
    assert {:cont, mounted} = Auth.on_mount(__MODULE__, %{}, session, socket())
    assert Routes.path(mounted, "/admin/sessions") == "/host/admin/sessions"
    assert Routes.path(mounted, "/elsewhere") == "/elsewhere"
    assert Auth.current?(mounted.assigns.admin_access)
    refute Auth.current?({__MODULE__, nil})
  end

  test "revocation stops event, navigation, timer and payload access" do
    Process.put(:authorized, true)
    session = %{"admin_host" => session(nil)}
    assert {:cont, mounted} = Auth.on_mount(__MODULE__, %{}, session, socket())
    assert {:cont, _} = Lifecycle.handle_event("refresh", %{}, mounted)
    assert {:cont, _} = Lifecycle.handle_params(%{}, "/admin", mounted)

    assert {:halt, %{redirected: nil}} =
             Lifecycle.handle_info(:jidoka_admin_check_access, mounted)

    Process.put(:authorized, false)

    for result <- [
          Lifecycle.handle_event("refresh", %{}, mounted),
          Lifecycle.handle_event("filter-instances", %{"fleet" => %{}}, mounted),
          Lifecycle.handle_params(%{"instance" => "instance:one"}, "/admin/runtime", mounted),
          Lifecycle.handle_params(%{}, "/admin", mounted),
          Lifecycle.handle_info(:jidoka_admin_check_access, mounted),
          Lifecycle.handle_info(:refresh, mounted)
        ] do
      assert {:halt, %{redirected: {:redirect, %{to: "/"}}}} = result
    end

    payload = Phoenix.Component.assign(mounted, :access, mounted.assigns.admin_access)

    assert {:noreply, %{redirected: {:live, :redirect, %{to: "/"}}}} =
             TracePayload.handle_event("load", %{}, payload)
  end

  defp socket do
    %Socket{
      router: JidokaWeb.Router,
      transport_pid: self(),
      private: %{lifecycle: %Lifecycle{}, live_temp: %{}}
    }
  end
end
