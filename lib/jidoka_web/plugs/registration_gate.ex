defmodule JidokaWeb.Plugs.RegistrationGate do
  @moduledoc false

  @behaviour Plug

  import Phoenix.Controller, only: [put_flash: 3, redirect: 2]
  import Plug.Conn

  alias JidokaLink.BrowserAuth

  @routes BrowserAuth.route_paths()
  @register_segments String.split(@routes.register, "/", trim: true)
  @auth_segments String.split(@routes.auth, "/", trim: true)

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    cond do
      not registration_request?(conn) ->
        conn

      BrowserAuth.owner_email_configured?() ->
        conn
        |> redirect(to: JidokaWeb.path(conn, @routes.sign_in))
        |> halt()

      true ->
        gate_registration(conn)
    end
  end

  if BrowserAuth.local_device_authentication?() do
    defp gate_registration(conn) do
      conn
      |> put_flash(:error, "Create the owner from local setup.")
      |> redirect(to: JidokaWeb.path(conn, "/"))
      |> halt()
    end
  else
    defp gate_registration(conn) do
      case JidokaLink.onboarding({:access, :registration, conn.assigns[:jidoka_user]}) do
        :allow ->
          conn

        {:deny, _reason} ->
          conn
          |> put_flash(:error, "The owner account already exists.")
          |> redirect(to: JidokaWeb.path(conn, @routes.sign_in))
          |> halt()
      end
    end
  end

  defp registration_request?(%Plug.Conn{method: "GET"} = conn) do
    JidokaWeb.Routes.mount_path_info(conn) == @register_segments
  end

  defp registration_request?(%Plug.Conn{method: "POST"} = conn) do
    segments = JidokaWeb.Routes.mount_path_info(conn)
    List.starts_with?(segments, @auth_segments) and List.last(segments) == "register"
  end

  defp registration_request?(_conn), do: false
end
