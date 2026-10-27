defmodule JidokaWeb.LiveUserAuth do
  @moduledoc false

  import Phoenix.Component

  def on_mount(:live_user_required, _params, _session, socket) do
    case socket.assigns[:current_user] do
      %Jidoka.Accounts.User{} = user ->
        {:cont, assign(socket, :current_scope, Jidoka.Accounts.Scope.for_user(user))}

      _missing ->
        {:halt, Phoenix.LiveView.redirect(socket, to: Jidoka.Authentication.sign_in_path())}
    end
  end

  def on_mount(:live_no_user, _params, _session, socket) do
    if socket.assigns[:current_user] do
      {:halt, Phoenix.LiveView.redirect(socket, to: "/actors")}
    else
      {:cont, assign(socket, :current_scope, nil)}
    end
  end
end
