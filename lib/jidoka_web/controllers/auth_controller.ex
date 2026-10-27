defmodule JidokaWeb.AuthController do
  use JidokaWeb, :controller
  use AshAuthentication.Phoenix.Controller

  @impl true
  def success(conn, _activity, user, _token) do
    return_to = get_session(conn, :return_to) || ~p"/actors"

    conn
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
end
