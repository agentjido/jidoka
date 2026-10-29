defmodule JidokaWeb.AuthController do
  use JidokaWeb, :controller
  use AshAuthentication.Phoenix.Controller

  @impl true
  def success(conn, activity, user, _token) do
    _reconciled = Jidoka.Onboarding.reconcile_owner()
    return_to = return_to(conn, activity, user)

    conn
    |> configure_session(renew: true)
    |> delete_session(:return_to)
    |> store_in_session(user)
    |> assign(:current_user, user)
    |> redirect(to: return_to)
  end

  @impl true
  def failure(conn, _activity, _reason) do
    conn
    |> put_flash(:error, "The email or password is not correct.")
    |> redirect(to: Jidoka.Authentication.sign_in_path())
  end

  @impl true
  def sign_out(conn, _params) do
    conn
    |> clear_session(:jidoka)
    |> redirect(to: Jidoka.Authentication.sign_in_path())
  end

  defp return_to(conn, _activity, user) when is_struct(user, Jidoka.Accounts.User) do
    case Jidoka.Onboarding.access(:protected, user) do
      :allow -> get_session(conn, :return_to) || ~p"/actors"
      {:deny, _reason} -> ~p"/onboarding"
    end
  end

  defp return_to(conn, _activity, _user), do: get_session(conn, :return_to) || ~p"/actors"
end
