defmodule JidokaWeb.SystemWorkbenchLive do
  use JidokaWeb, :live_view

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

  defp load_health(socket), do: assign(socket, :health, Jidoka.system_health())

  defp health_label(value) when is_atom(value), do: value |> Atom.to_string() |> health_label()
  defp health_label(value) when is_binary(value), do: String.replace(value, "_", " ")
  defp health_label(_value), do: "unknown"

  defp health_class(value) when value in [:healthy, "healthy", "ready"],
    do: "border-success/30 bg-success/5 text-success"

  defp health_class(value) when value in [:degraded, "degraded", "pending"],
    do: "border-warning/30 bg-warning/5 text-warning"

  defp health_class(_value), do: "border-error/30 bg-error/5 text-error"

  defp value(map, key, default \\ "Unavailable"), do: Map.get(map, key, default)

  defp short_fingerprint(fingerprint) when is_binary(fingerprint),
    do: String.slice(fingerprint, 0, 16)

  defp short_fingerprint(_fingerprint), do: "Unavailable"
end
