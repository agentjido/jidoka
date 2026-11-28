defmodule JidokaWeb.AuthController do
  @moduledoc false

  use JidokaWeb, :controller
  use AshAuthentication.Phoenix.Controller

  alias JidokaLink.BrowserAuth
  alias JidokaWeb.Plugs.OnboardingGate

  @impl true
  def success(%{private: %{jidoka_provider_link?: true}} = conn, _activity, _user, _token) do
    conn
    |> put_flash(:info, "Sign-in provider linked.")
    |> redirect(to: JidokaWeb.path(conn, "/settings"))
  end

  def success(conn, _activity, user, _token) do
    return_to = return_to(conn, user)

    conn
    |> delete_session(:jidoka_return_to)
    |> BrowserAuth.store_in_session(user)
    |> assign(:jidoka_user, user)
    |> redirect(to: return_to)
  end

  @impl true
  def failure(conn, {_strategy, :register}, _reason) do
    conn
    |> put_flash(:error, "Could not create the owner account. Check your email and password.")
    |> redirect(to: JidokaWeb.path(conn, Link.authentication(:register_path)))
  end

  def failure(conn, {:magic_link, _phase}, _reason) do
    conn
    |> put_flash(:error, "This sign-in link is invalid or has expired.")
    |> redirect(to: JidokaWeb.path(conn, Link.authentication(:sign_in_path)))
  end

  def failure(conn, {provider, _phase}, _reason) when provider in [:github, :google] do
    target = if conn.private[:jidoka_provider_link?], do: "/settings", else: "/sign-in"

    conn
    |> put_flash(
      :error,
      "Could not sign in with this provider. Link the account in Settings first."
    )
    |> redirect(to: JidokaWeb.path(conn, target))
  end

  def failure(conn, _activity, _reason) do
    conn
    |> put_flash(:error, "The email or password is not correct.")
    |> redirect(to: JidokaWeb.path(conn, Link.authentication(:sign_in_path)))
  end

  @impl true
  def sign_out(conn, _params) do
    conn
    |> BrowserAuth.clear_session()
    |> redirect(to: JidokaWeb.path(conn, Link.authentication(:sign_in_path)))
  end

  @doc "Requests a sign-in link for the supplied email."
  def request_magic_link(conn, params) do
    if BrowserAuth.magic_link?(conn) do
      email = get_in(params, ["user", "email"])

      if is_binary(email) and byte_size(email) in 1..320,
        do: BrowserAuth.request_magic_link(email)

      conn
      |> put_flash(:info, "If this is the owner email, Jidoka will send a sign-in link.")
      |> redirect(to: JidokaWeb.path(conn, Link.authentication(:sign_in_path)))
    else
      send_resp(conn, 404, "")
    end
  end

  @doc "Starts the sign-in flow that links a provider to the owner."
  def link_provider(conn, %{"provider" => provider}) do
    case BrowserAuth.begin_provider_link(conn, provider) do
      {:ok, conn} ->
        conn

      {:error, _reason} ->
        conn
        |> put_flash(:error, "Could not start provider linking.")
        |> redirect(to: JidokaWeb.path(conn, "/settings"))
    end
  end

  defp return_to(conn, user) do
    if Link.authentication({:scope, user}) &&
         Link.onboarding({:access, :protected, user}) != :allow do
      JidokaWeb.path(conn, ~p"/")
    else
      return_to = get_session(conn, :jidoka_return_to)
      prefix = JidokaWeb.Routes.prefix(conn)

      if is_binary(return_to) and
           (return_to == prefix or String.starts_with?(return_to, prefix <> "/")) do
        return_to
      else
        OnboardingGate.entry_path(conn, user)
      end
    end
  end
end
