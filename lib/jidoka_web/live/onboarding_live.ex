defmodule JidokaWeb.OnboardingLive do
  use JidokaWeb, :live_view

  alias Jidoka.{AIConnections, Credentials}
  alias Jidoka.Accounts

  @empty_scan %{harnesses: [], local_llms: []}

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Connect AI")
      |> assign(:scan, @empty_scan)
      |> assign(:scanning, connected?(socket))
      |> assign(:selected_provider, nil)
      |> assign(:search_form, to_form(%{"query" => ""}, as: :search))
      |> assign(:provider_form, provider_form())
      |> load_providers("")

    socket = if connected?(socket), do: start_scan(socket), else: socket
    {:ok, socket}
  end

  @impl true
  def handle_event("search-providers", %{"search" => %{"query" => query}}, socket) do
    {:noreply,
     socket
     |> assign(:search_form, to_form(%{"query" => query}, as: :search))
     |> load_providers(query)}
  end

  def handle_event("select-provider", %{"provider" => provider_id}, socket) do
    case Credentials.fetch_provider(provider_id) do
      {:ok, provider} ->
        {:noreply,
         socket
         |> assign(:selected_provider, provider)
         |> assign(:provider_form, provider_form(provider))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Select a supported provider.")}
    end
  end

  def handle_event("cancel-provider", _params, socket) do
    {:noreply,
     socket
     |> assign(:selected_provider, nil)
     |> assign(:provider_form, provider_form())}
  end

  def handle_event(
        "save-provider",
        %{"connection" => %{"api_key" => api_key, "provider" => provider_id}},
        socket
      ) do
    with {:ok, provider} <- Credentials.fetch_provider(provider_id),
         :ok <- Credentials.put(provider.id, api_key) do
      {:noreply,
       socket
       |> assign(:selected_provider, nil)
       |> assign(:provider_form, provider_form())
       |> load_providers("")
       |> put_flash(:info, "#{provider.name} key saved.")}
    else
      {:error, :empty_api_key} ->
        {:noreply, put_flash(socket, :error, "Enter an API key.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Jidoka could not save this API key.")}
    end
  end

  def handle_event("rescan", _params, socket) do
    {:noreply, start_scan(socket)}
  end

  def handle_event("continue", _params, socket) do
    if can_continue?(socket) do
      case Accounts.complete_onboarding(socket.assigns.current_scope.user) do
        {:ok, _user} ->
          {:noreply, push_navigate(socket, to: ~p"/actors")}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Jidoka could not finish setup.")}
      end
    else
      {:noreply, put_flash(socket, :error, "Connect one AI service to continue.")}
    end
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

  defp start_scan(socket) do
    socket
    |> assign(:scanning, true)
    |> start_async(:scan_ai_connections, &AIConnections.scan/0)
  end

  defp load_providers(socket, query) do
    providers = Credentials.statuses()
    normalized_query = query |> String.trim() |> String.downcase()

    results =
      providers
      |> Enum.filter(&matches?(&1, normalized_query))
      |> Enum.take(if(normalized_query == "", do: 6, else: 8))

    socket
    |> assign(:providers, providers)
    |> assign(:configured_providers, Enum.reject(providers, &(&1.source == :missing)))
    |> assign(:provider_results, results)
  end

  defp matches?(provider, ""), do: provider.preferred

  defp matches?(provider, query) do
    provider.name |> String.downcase() |> String.contains?(query) or
      provider.id |> Atom.to_string() |> String.contains?(query)
  end

  defp provider_form(provider \\ nil) do
    provider_id = if provider, do: Atom.to_string(provider.id), else: ""
    to_form(%{"provider" => provider_id, "api_key" => ""}, as: :connection)
  end

  defp can_continue?(socket) do
    can_continue?(socket.assigns.configured_providers, socket.assigns.scan)
  end

  defp can_continue?(configured_providers, scan),
    do: configured_providers != [] or AIConnections.usable?(scan)

  defp local_connections(scan) do
    scan.harnesses ++ Enum.filter(scan.local_llms, & &1.ready)
  end

  defp connection_status(%{authenticated: true, ready: true}), do: "Ready"
  defp connection_status(%{authenticated: :unknown, ready: true}), do: "Detected"
  defp connection_status(%{ready: true}), do: "Ready"
  defp connection_status(_connection), do: "Needs attention"

  defp connection_detail(%{version: version}) when is_binary(version), do: version

  defp connection_detail(%{models: models}) do
    case length(models) do
      1 -> "1 local model"
      count -> "#{count} local models"
    end
  end

  defp connection_detail(_connection), do: "Available on this computer"

  defp provider_status(:environment), do: "From environment"
  defp provider_status(:stored), do: "Key saved"
end
