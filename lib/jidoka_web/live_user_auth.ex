defmodule JidokaWeb.LiveUserAuth do
  @moduledoc false

  import Phoenix.Component

  alias Jidoka.Accounts.{Scope, User}
  alias Jidoka.Onboarding

  def on_mount(:live_user_required, _params, _session, socket) do
    case socket.assigns[:current_user] do
      %User{} = user ->
        case Onboarding.access(:protected, user) do
          :allow -> {:cont, assign(socket, :current_scope, Scope.for_user(user))}
          {:deny, _reason} -> {:halt, Phoenix.LiveView.redirect(socket, to: "/onboarding")}
        end

      _missing ->
        path =
          case Onboarding.access(:protected) do
            :allow -> Jidoka.Authentication.sign_in_path()
            {:deny, _reason} -> "/onboarding"
          end

        {:halt, Phoenix.LiveView.redirect(socket, to: path)}
    end
  end

  def on_mount(:live_no_user, _params, _session, socket) do
    case socket.assigns[:current_user] do
      %User{} = user ->
        path =
          if Onboarding.access(:protected, user) == :allow, do: "/actors", else: "/onboarding"

        {:halt, Phoenix.LiveView.redirect(socket, to: path)}

      _missing ->
        if socket.assigns[:live_action] == :register and
             Onboarding.access(:registration) != :allow do
          {:halt, Phoenix.LiveView.redirect(socket, to: Jidoka.Authentication.sign_in_path())}
        else
          {:cont, assign(socket, :current_scope, nil)}
        end
    end
  end

  def on_mount(:live_onboarding, _params, _session, socket) do
    user = socket.assigns[:current_user]

    case Onboarding.access(:onboarding, user) do
      :allow ->
        scope = if is_struct(user, User), do: Scope.for_user(user), else: nil
        {:cont, assign(socket, :current_scope, scope)}

      {:deny, :already_complete} ->
        path = if is_struct(user, User), do: "/actors", else: Jidoka.Authentication.sign_in_path()
        {:halt, Phoenix.LiveView.redirect(socket, to: path)}

      {:deny, _reason} ->
        {:halt, Phoenix.LiveView.redirect(socket, to: Jidoka.Authentication.sign_in_path())}
    end
  end
end
