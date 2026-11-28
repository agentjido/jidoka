defmodule JidokaWeb.LiveUserAuth do
  @moduledoc false

  import Phoenix.Component

  alias JidokaLink, as: Link
  alias JidokaWeb.Plugs.OnboardingGate

  @doc "Loads and checks the signed-in user for the LiveView."
  def on_mount(:live_user_required, _params, _session, socket) do
    case Link.authentication({:scope, socket.assigns[:jidoka_user]}) do
      %{user: user} = scope ->
        case Link.onboarding({:access, :protected, user}) do
          :allow ->
            {:cont, assign(socket, :current_scope, with_binding(scope, socket))}

          {:deny, _reason} ->
            {:halt, Phoenix.LiveView.redirect(socket, to: JidokaWeb.path(socket, "/"))}
        end

      nil ->
        path =
          case Link.onboarding({:access, :protected, nil}) do
            :allow -> Link.authentication(:sign_in_path)
            {:deny, _reason} -> "/"
          end

        {:halt, Phoenix.LiveView.redirect(socket, to: JidokaWeb.path(socket, path))}
    end
  end

  def on_mount(:live_no_user, _params, _session, socket) do
    case Link.authentication({:scope, socket.assigns[:jidoka_user]}) do
      %{user: user} ->
        {:halt, Phoenix.LiveView.redirect(socket, to: OnboardingGate.entry_path(socket, user))}

      nil ->
        if socket.assigns[:live_action] == :register and
             Link.onboarding({:access, :registration, nil}) != :allow do
          {:halt,
           Phoenix.LiveView.redirect(socket,
             to: JidokaWeb.path(socket, Link.authentication(:sign_in_path))
           )}
        else
          {:cont, assign(socket, :current_scope, nil)}
        end
    end
  end

  def on_mount(:live_optional_user, _params, _session, socket) do
    scope = Link.authentication({:scope, socket.assigns[:jidoka_user]})
    {:cont, assign(socket, :current_scope, with_binding(scope, socket))}
  end

  defp with_binding(nil, _socket), do: nil

  defp with_binding(scope, socket),
    do: Map.put(scope, :binding_id, socket.assigns[:jidoka_binding_id])
end
