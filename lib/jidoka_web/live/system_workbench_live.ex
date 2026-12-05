defmodule JidokaWeb.SystemWorkbenchLive do
  @moduledoc false

  use JidokaWeb, :live_view

  alias Jidoka.UI

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "System workbench")
     |> load_health()}
  end

  @impl true
  def handle_event("refresh-health", _params, socket) do
    {:noreply,
     socket
     |> load_health()
     |> put_flash(:info, "System health refreshed.")}
  end

  defp load_health(socket), do: assign(socket, :health, Link.system_health())

  defp health_label(value) when is_atom(value), do: value |> Atom.to_string() |> health_label()
  defp health_label(value) when is_binary(value), do: String.replace(value, "_", " ")
  defp health_label(_value), do: "unknown"

  defp health_state(value) when value in [:healthy, "healthy", "ready"], do: "ready"
  defp health_state(value) when value in [:degraded, "degraded", "pending"], do: "warning"
  defp health_state(_value), do: "failed"
end
