defmodule JidokaWeb.Plugs.OnboardingGate do
  @moduledoc false

  @behaviour Plug

  import Phoenix.Controller, only: [put_flash: 3, redirect: 2]
  import Plug.Conn

  alias Jidoka.Accounts.User
  alias Jidoka.Onboarding

  @product_prefixes ["/agents", "/actions", "/system", "/settings"]

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    cond do
      registration_request?(conn) -> gate_registration(conn)
      first_run_entry?(conn) -> gate_first_run_entry(conn)
      product_request?(conn) -> gate_product(conn)
      true -> conn
    end
  end

  defp gate_registration(conn) do
    if local_device_profile?() do
      conn
      |> put_flash(:error, "Create the owner from local setup.")
      |> redirect(to: "/")
      |> halt()
    else
      case Onboarding.access(:registration, conn.assigns[:current_user]) do
        :allow ->
          conn

        {:deny, _reason} ->
          conn
          |> put_flash(:error, "The owner account already exists.")
          |> redirect(to: Jidoka.Authentication.sign_in_path())
          |> halt()
      end
    end
  end

  defp local_device_profile? do
    :jidoka
    |> Application.fetch_env!(:authentication)
    |> Map.fetch!(:profile)
    |> Kernel.==(:desktop)
  end

  defp gate_first_run_entry(conn) do
    case Onboarding.access(:onboarding, conn.assigns[:current_user]) do
      :allow ->
        conn

      {:deny, :already_complete} ->
        conn
        |> redirect(to: completed_entry_path(conn))
        |> halt()

      {:deny, _reason} ->
        conn
        |> redirect(to: Jidoka.Authentication.sign_in_path())
        |> halt()
    end
  end

  defp gate_product(conn) do
    case Onboarding.access(:protected, conn.assigns[:current_user]) do
      :allow ->
        conn

      {:deny, _reason} ->
        conn
        |> redirect(to: "/")
        |> halt()
    end
  end

  defp completed_entry_path(%Plug.Conn{assigns: %{current_user: %User{}}}), do: "/agents"
  defp completed_entry_path(_conn), do: Jidoka.Authentication.sign_in_path()

  defp registration_request?(%Plug.Conn{method: "GET", request_path: path}) do
    path == Jidoka.Authentication.register_path()
  end

  defp registration_request?(%Plug.Conn{method: "POST", request_path: path}) do
    String.starts_with?(path, Jidoka.Authentication.auth_routes_prefix() <> "/") and
      String.ends_with?(path, "/register")
  end

  defp registration_request?(_conn), do: false

  defp first_run_entry?(%Plug.Conn{method: "GET", request_path: "/"}), do: true
  defp first_run_entry?(_conn), do: false

  defp product_request?(%Plug.Conn{request_path: path}) do
    Enum.any?(@product_prefixes, fn prefix ->
      path == prefix or String.starts_with?(path, prefix <> "/")
    end)
  end
end
