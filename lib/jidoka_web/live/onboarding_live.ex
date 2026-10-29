defmodule JidokaWeb.OnboardingLive do
  use JidokaWeb, :live_view

  alias Jidoka.{AIConnections, Credentials, Onboarding}

  @empty_scan %{harnesses: [], local_llms: []}

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns[:current_user]
    owner? = Onboarding.access(:owner_mutation, user) == :allow
    can_scan? = Onboarding.access(:scan, user) == :allow
    owner_registered? = owner_registered?()

    socket =
      socket
      |> assign(:page_title, "Connect AI")
      |> assign(:scan, @empty_scan)
      |> assign(:scanning, connected?(socket) and can_scan?)
      |> assign(:can_scan?, can_scan?)
      |> assign(:owner?, owner?)
      |> assign(:owner_registered?, owner_registered?)
      |> assign(:selected_provider, nil)
      |> assign(:search_form, to_form(%{"query" => ""}, as: :search))
      |> assign(:provider_form, provider_form())
      |> load_providers("")

    socket = if connected?(socket) and can_scan?, do: start_scan(socket), else: socket
    {:ok, socket}
  end

  @impl true
  def handle_event("search-providers", %{"search" => %{"query" => query}}, socket) do
    if owner_authorized?(socket) do
      {:noreply,
       socket
       |> assign(:search_form, to_form(%{"query" => query}, as: :search))
       |> load_providers(query)}
    else
      denied(socket)
    end
  end

  def handle_event("select-provider", %{"provider" => provider_id}, socket) do
    if owner_authorized?(socket) do
      case Credentials.fetch_provider(provider_id) do
        {:ok, provider} ->
          {:noreply,
           socket
           |> assign(:selected_provider, provider)
           |> assign(:provider_form, provider_form(provider))}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Select a supported provider.")}
      end
    else
      denied(socket)
    end
  end

  def handle_event("cancel-provider", _params, socket) do
    if owner_authorized?(socket) do
      {:noreply,
       socket
       |> assign(:selected_provider, nil)
       |> assign(:provider_form, provider_form())}
    else
      denied(socket)
    end
  end

  def handle_event(
        "save-provider",
        %{"connection" => %{"api_key" => api_key, "provider" => provider_id}},
        socket
      ) do
    with true <- owner_authorized?(socket),
         {:ok, provider} <- Credentials.fetch_provider(provider_id),
         :ok <- Credentials.put(provider.id, api_key) do
      {:noreply,
       socket
       |> assign(:selected_provider, nil)
       |> assign(:provider_form, provider_form())
       |> load_providers("")
       |> put_flash(:info, "#{provider.name} key saved.")}
    else
      false ->
        denied(socket)

      {:error, :empty_api_key} ->
        {:noreply, put_flash(socket, :error, "Enter an API key.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Jidoka could not save this API key.")}
    end
  end

  def handle_event("rescan", _params, socket) do
    if scan_authorized?(socket), do: {:noreply, start_scan(socket)}, else: denied(socket)
  end

  def handle_event("continue", _params, socket) do
    if owner_authorized?(socket) and can_continue?(socket) do
      case complete_setup(socket.assigns.scan) do
        {:ok, _snapshot} ->
          {:noreply, push_navigate(socket, to: ~p"/actors")}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Jidoka could not finish setup.")}
      end
    else
      {:noreply, put_flash(socket, :error, "Sign in and connect one AI service to continue.")}
    end
  end

  @impl true
  def handle_async(:scan_ai_connections, {:ok, scan}, socket) do
    {:noreply,
     socket
     |> assign(:scan, display_scan(scan))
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

  defp complete_setup(scan) do
    with {:ok, _snapshot} <- Onboarding.start("Jido"),
         {:ok, _result} <- Onboarding.scan(scan: scan),
         {:ok, _snapshot} <- Onboarding.reconcile_owner(),
         {:ok, _result} <- Onboarding.scan(scan: scan),
         {:ok, _snapshot} <- Onboarding.verify_connection(),
         {:ok, snapshot} <- Onboarding.complete() do
      {:ok, snapshot}
    end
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

  defp owner_authorized?(socket) do
    Onboarding.access(:owner_mutation, socket.assigns[:current_user]) == :allow
  end

  defp scan_authorized?(socket) do
    Onboarding.access(:scan, socket.assigns[:current_user]) == :allow
  end

  defp denied(socket) do
    {:noreply, put_flash(socket, :error, "The owner must sign in to make this change.")}
  end

  defp owner_registered? do
    case Onboarding.snapshot() do
      {:ok, snapshot} -> snapshot.owner_registered?
      {:error, _reason} -> true
    end
  end

  defp display_scan(scan) do
    assessment =
      AIConnections.assess(scan,
        available_models: fn _opts -> [] end,
        provider_sources: %{}
      )

    Enum.reduce(assessment.findings, @empty_scan, fn
      %{kind: :harness} = finding, safe ->
        harness = %{
          id: finding.id,
          name: finding.name,
          installed: true,
          ready: finding.status == :ready,
          authenticated: :unknown
        }

        Map.update!(safe, :harnesses, &(&1 ++ [harness]))

      %{kind: :local_model_server} = finding, safe ->
        local_llm = %{
          id: finding.id,
          name: finding.name,
          ready: finding.status == :ready,
          models: List.duplicate(:redacted, finding.model_count)
        }

        Map.update!(safe, :local_llms, &(&1 ++ [local_llm]))

      _finding, safe ->
        safe
    end)
  end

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
