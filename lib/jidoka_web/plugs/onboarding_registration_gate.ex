defmodule JidokaWeb.Plugs.OnboardingRegistrationGate do
  @moduledoc false

  @behaviour Plug

  import Phoenix.Controller, only: [put_flash: 3, redirect: 2]
  import Plug.Conn

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    if registration_request?(conn) and
         Jidoka.Onboarding.access(:registration, conn.assigns[:current_user]) != :allow do
      conn
      |> put_flash(:error, "The owner account already exists.")
      |> redirect(to: Jidoka.Authentication.sign_in_path())
      |> halt()
    else
      conn
    end
  end

  defp registration_request?(%Plug.Conn{method: "POST", request_path: path}) do
    String.starts_with?(path, Jidoka.Authentication.auth_routes_prefix() <> "/") and
      String.ends_with?(path, "/register")
  end

  defp registration_request?(_conn), do: false
end
