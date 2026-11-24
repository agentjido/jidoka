defmodule JidokaWeb.AuthController do
  use JidokaWeb, :controller
  use AshAuthentication.Phoenix.Controller

  alias JidokaLink.BrowserAuth

  @impl true
  def success(conn, activity, user, _token) do
    _reconciled = Link.onboarding(:reconcile_owner)
    return_to = return_to(conn, activity, user)

    conn
    |> configure_session(renew: true)
    |> delete_session(:return_to)
    |> BrowserAuth.store_in_session(user)
    |> assign(:current_user, user)
    |> redirect(to: return_to)
  end

  @impl true
  def failure(conn, {_strategy, :register}, _reason) do
    conn
    |> put_flash(:error, "Could not create the owner account. Check your email and password.")
    |> redirect(to: Link.authentication(:register_path))
  end

  def failure(conn, _activity, _reason) do
    conn
    |> put_flash(:error, "The email or password is not correct.")
    |> redirect(to: Link.authentication(:sign_in_path))
  end

  @impl true
  def sign_out(conn, _params) do
    conn
    |> BrowserAuth.clear_session()
    |> redirect(to: Link.authentication(:sign_in_path))
  end

  defp return_to(conn, _activity, user) do
    if Link.authentication({:scope, user}) &&
         Link.onboarding({:access, :protected, user}) != :allow do
      ~p"/"
    else
      get_session(conn, :return_to) || ~p"/agents"
    end
  end
end
