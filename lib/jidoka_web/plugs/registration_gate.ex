defmodule JidokaWeb.Plugs.RegistrationGate do
  @moduledoc false

  @behaviour Plug

  import Phoenix.Controller, only: [put_flash: 3, redirect: 2]
  import Plug.Conn

  alias JidokaLink, as: Link

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    if registration_request?(conn), do: gate_registration(conn), else: conn
  end

  if Link.authentication(:local_device?) do
    defp gate_registration(conn) do
      conn
      |> put_flash(:error, "Create the owner from local setup.")
      |> redirect(to: "/")
      |> halt()
    end
  else
    defp gate_registration(conn) do
      case Link.onboarding({:access, :registration, conn.assigns[:current_user]}) do
        :allow ->
          conn

        {:deny, _reason} ->
          conn
          |> put_flash(:error, "The owner account already exists.")
          |> redirect(to: Link.authentication(:sign_in_path))
          |> halt()
      end
    end
  end

  defp registration_request?(%Plug.Conn{method: "GET", request_path: path}) do
    path == Link.authentication(:register_path)
  end

  defp registration_request?(%Plug.Conn{method: "POST", request_path: path}) do
    String.starts_with?(path, Link.authentication(:auth_routes_prefix) <> "/") and
      String.ends_with?(path, "/register")
  end

  defp registration_request?(_conn), do: false
end
