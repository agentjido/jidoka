defmodule JidokaWeb.LiveUserAuth do
  @moduledoc false

  import Phoenix.Component

  alias JidokaLink, as: Link

  def on_mount(:live_user_required, _params, _session, socket) do
    case Link.authentication({:scope, socket.assigns[:current_user]}) do
      %{user: user} = scope ->
        case Link.onboarding({:access, :protected, user}) do
          :allow -> {:cont, assign(socket, :current_scope, scope)}
          {:deny, _reason} -> {:halt, Phoenix.LiveView.redirect(socket, to: "/")}
        end

      nil ->
        path =
          case Link.onboarding({:access, :protected, nil}) do
            :allow -> Link.authentication(:sign_in_path)
            {:deny, _reason} -> "/"
          end

        {:halt, Phoenix.LiveView.redirect(socket, to: path)}
    end
  end

  def on_mount(:live_no_user, _params, _session, socket) do
    case Link.authentication({:scope, socket.assigns[:current_user]}) do
      %{user: user} ->
        path =
          if Link.onboarding({:access, :protected, user}) == :allow, do: "/agents", else: "/"

        {:halt, Phoenix.LiveView.redirect(socket, to: path)}

      nil ->
        if socket.assigns[:live_action] == :register and
             Link.onboarding({:access, :registration, nil}) != :allow do
          {:halt, Phoenix.LiveView.redirect(socket, to: Link.authentication(:sign_in_path))}
        else
          {:cont, assign(socket, :current_scope, nil)}
        end
    end
  end

  def on_mount(:live_optional_user, _params, _session, socket) do
    scope = Link.authentication({:scope, socket.assigns[:current_user]})
    {:cont, assign(socket, :current_scope, scope)}
  end
end
