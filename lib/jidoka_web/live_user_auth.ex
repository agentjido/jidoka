defmodule JidokaWeb.LiveUserAuth do
  @moduledoc false

  import Phoenix.Component

  def on_mount(:live_user_required, _params, _session, socket) do
    case socket.assigns[:current_user] do
      %Jidoka.Accounts.User{} = user ->
        if Jidoka.Accounts.onboarding_required?(user) and
             socket.view != JidokaWeb.OnboardingLive do
          {:halt, Phoenix.LiveView.redirect(socket, to: "/onboarding")}
        else
          {:cont, assign(socket, :current_scope, Jidoka.Accounts.Scope.for_user(user))}
        end

      _missing ->
        {:halt, Phoenix.LiveView.redirect(socket, to: Jidoka.Authentication.sign_in_path())}
    end
  end

  def on_mount(:live_no_user, _params, _session, socket) do
    case socket.assigns[:current_user] do
      %Jidoka.Accounts.User{} = user ->
        path = if Jidoka.Accounts.onboarding_required?(user), do: "/onboarding", else: "/actors"
        {:halt, Phoenix.LiveView.redirect(socket, to: path)}

      _missing ->
        {:cont, assign(socket, :current_scope, nil)}
    end
  end
end
