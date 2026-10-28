defmodule JidokaWeb.SettingsLive do
  use JidokaWeb, :live_view

  alias Jidoka.AIConnections

  @empty_scan %{harnesses: [], local_llms: []}

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Models")
      |> assign(:scan, @empty_scan)
      |> assign(:scanning, connected?(socket))
      |> load_credentials()

    socket = if connected?(socket), do: start_scan(socket), else: socket
    {:ok, socket}
  end

  @impl true
  def handle_event("save-credential", %{"api_key" => api_key, "provider" => provider}, socket) do
    with {:ok, provider} <- parse_provider(provider),
         :ok <- Jidoka.Credentials.put(provider, api_key) do
      {:noreply,
       socket
       |> load_credentials()
       |> put_flash(:info, "Provider key saved.")}
    else
      {:error, :empty_api_key} ->
        {:noreply, put_flash(socket, :error, "Enter a provider key.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Jidoka could not save the provider key.")}
    end
  end

  def handle_event("remove-credential", %{"provider" => provider}, socket) do
    with {:ok, provider} <- parse_provider(provider),
         :ok <- Jidoka.Credentials.delete(provider) do
      {:noreply,
       socket
       |> load_credentials()
       |> put_flash(:info, "Provider key removed.")}
    else
      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Jidoka could not remove the provider key.")}
    end
  end

  def handle_event("rescan-local-models", _params, socket) do
    {:noreply, start_scan(socket)}
  end

  @impl true
  def handle_async(:scan_ai_connections, {:ok, scan}, socket) do
    {:noreply,
     socket
     |> assign(:scan, scan)
     |> assign(:scanning, false)}
  end

  def handle_async(:scan_ai_connections, {:exit, _reason}, socket) do
    {:noreply, assign(socket, :scanning, false)}
  end

  defp load_credentials(socket) do
    assign(socket, :providers, Jidoka.Credentials.statuses())
  end

  defp start_scan(socket) do
    socket
    |> assign(:scanning, true)
    |> start_async(:scan_ai_connections, &AIConnections.scan/0)
  end

  defp local_models(scan) do
    detected = Map.new(scan.local_llms, &{&1.id, &1})

    Enum.map(AIConnections.local_model_servers(), fn server ->
      server
      |> Map.merge(%{ready: false, models: []})
      |> Map.merge(Map.get(detected, server.id, %{}))
    end)
  end

  defp local_model_status(%{ready: true}), do: "Ready"
  defp local_model_status(_model), do: "Not running"

  defp local_model_status_class(%{ready: true}), do: "badge-success"
  defp local_model_status_class(_model), do: "badge-ghost"

  defp local_model_summary(%{ready: true, models: models}) do
    case length(models) do
      1 -> "1 model available"
      count -> "#{count} models available"
    end
  end

  defp local_model_summary(%{id: :ollama}), do: "Start Ollama to make local models available."

  defp local_model_summary(%{id: :lmstudio}),
    do: "Start the LM Studio local server to make models available."

  defp parse_provider(value) do
    case Enum.find(Jidoka.Credentials.providers(), &(Atom.to_string(&1.id) == value)) do
      nil -> {:error, :unsupported_provider}
      provider -> {:ok, provider.id}
    end
  end

  defp status_label(:environment), do: "Environment override"
  defp status_label(:stored), do: "Configured"
  defp status_label(:missing), do: "Not configured"

  defp status_class(:environment), do: "badge-info"
  defp status_class(:stored), do: "badge-success"
  defp status_class(:missing), do: "badge-ghost"
end
