defmodule JidokaWeb.SettingsLive do
  use JidokaWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Settings")
     |> load_credentials()}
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

  defp load_credentials(socket) do
    assign(socket, :providers, Jidoka.Credentials.statuses())
  end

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
