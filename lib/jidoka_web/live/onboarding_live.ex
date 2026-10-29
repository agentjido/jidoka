defmodule JidokaWeb.OnboardingLive do
  use JidokaWeb, :live_view

  require Logger

  import JidokaWeb.ActorWorkbenchLive.Components, only: [agent_mark: 1]

  alias Jidoka.{Credentials, Onboarding}
  alias Jidoka.Onboarding.{Access, GuideAgent, ScanResult, Snapshot}

  @impl true
  def mount(_params, _session, socket) do
    case Onboarding.snapshot() do
      {:ok, snapshot} ->
        socket =
          socket
          |> assign_initial_state(snapshot)
          |> refresh_access()
          |> load_providers("")
          |> resume_workflow()

        {:ok, socket}

      {:error, _reason} ->
        {:ok,
         socket
         |> assign_initial_state(fallback_snapshot())
         |> set_guide_error(:state_unavailable)
         |> assign(:owner?, false)
         |> assign(:can_scan?, false)
         |> assign(:provider_results, [])}
    end
  end

  @impl true
  def handle_event("start-agent", %{"agent" => %{"name" => name}}, socket) do
    if scan_authorized?(socket) do
      case Onboarding.start(name) do
        {:ok, snapshot} ->
          {:noreply,
           socket
           |> assign(:snapshot, snapshot)
           |> assign(:agent_form, agent_form(snapshot.agent_name))
           |> refresh_access()
           |> start_scan()}

        {:error, :invalid_agent_name} ->
          {:noreply, put_flash(socket, :error, "Enter a shorter agent name.")}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Jidoka could not start the guide.")}
      end
    else
      denied(socket)
    end
  end

  def handle_event("retry-scan", _params, socket) do
    if scan_authorized?(socket), do: {:noreply, start_scan(socket)}, else: denied(socket)
  end

  def handle_event("retry-finish", _params, socket) do
    if owner_authorized?(socket), do: {:noreply, start_finish(socket)}, else: denied(socket)
  end

  def handle_event("change-provider", _params, socket) do
    if owner_authorized?(socket) do
      case Onboarding.reset_connection() do
        {:ok, snapshot} ->
          {:noreply,
           socket
           |> assign(:snapshot, snapshot)
           |> assign(:selected_provider, nil)
           |> reconcile_guide(snapshot)
           |> refresh_access()
           |> load_providers("")}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Jidoka could not change the provider.")}
      end
    else
      denied(socket)
    end
  end

  def handle_event("search-providers", %{"search" => %{"query" => query}}, socket) do
    if owner_authorized?(socket) do
      {:noreply,
       socket
       |> assign(:search_form, search_form(query))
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
       |> start_scan()}
    else
      false ->
        denied(socket)

      {:error, :empty_api_key} ->
        {:noreply, put_flash(socket, :error, "Enter an API key.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Jidoka could not save this API key.")}
    end
  end

  @impl true
  def handle_async(:scan_system, {:ok, {:ok, %ScanResult{} = result}}, socket) do
    socket =
      socket
      |> assign(:snapshot, result.snapshot)
      |> assign(:scan_result, result)
      |> transition_guide(:scan_succeeded, %{phase: result.snapshot.phase})
      |> refresh_access()
      |> load_providers("")

    {:noreply, maybe_finish(socket)}
  end

  def handle_async(:scan_system, {:ok, {:error, _reason}}, socket) do
    {:noreply,
     socket
     |> transition_guide(:scan_failed)}
  end

  def handle_async(:scan_system, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> transition_guide(:scan_failed)}
  end

  def handle_async(:finish_setup, {:ok, {:ok, %Snapshot{} = snapshot}}, socket) do
    {:noreply,
     socket
     |> assign(:snapshot, snapshot)
     |> transition_guide(:completed)
     |> push_navigate(to: ~p"/")}
  end

  def handle_async(:finish_setup, {:ok, {:error, reason}}, socket) do
    error = finish_error(reason)

    {:noreply,
     socket
     |> transition_guide(:finish_failed, %{error: error})}
  end

  def handle_async(:finish_setup, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> transition_guide(:finish_failed, %{error: :connection_unavailable})}
  end

  defp resume_workflow(socket) do
    if connected?(socket) do
      case socket.assigns.snapshot do
        %Snapshot{phase: :welcome, started_at: %DateTime{}} -> start_scan(socket)
        %Snapshot{phase: :provisioning} -> maybe_finish(socket)
        _snapshot -> socket
      end
    else
      socket
    end
  end

  defp start_scan(socket) do
    socket
    |> transition_guide(:scan_started)
    |> start_async(:scan_system, fn -> Onboarding.scan(scan_options()) end)
  end

  defp maybe_finish(%{assigns: %{snapshot: %Snapshot{phase: :provisioning}}} = socket) do
    if owner_authorized?(socket), do: start_finish(socket), else: socket
  end

  defp maybe_finish(socket), do: socket

  defp start_finish(socket) do
    socket
    |> transition_guide(:finish_started)
    |> start_async(:finish_setup, fn ->
      with {:ok, _snapshot} <- Onboarding.verify_connection(verify_options()) do
        Onboarding.complete()
      end
    end)
  end

  defp refresh_access(socket) do
    user = socket.assigns[:current_user]
    snapshot = socket.assigns.snapshot
    profile = Jidoka.Authentication.profile()

    socket
    |> assign(:owner?, Access.decide(:owner_mutation, snapshot, user, profile) == :allow)
    |> assign(:can_scan?, Access.decide(:scan, snapshot, user, profile) == :allow)
  end

  defp load_providers(%{assigns: %{owner?: false}} = socket, _query) do
    assign(socket, :provider_results, [])
  end

  defp load_providers(socket, query) do
    providers = Credentials.statuses()
    normalized_query = query |> String.trim() |> String.downcase()

    results =
      providers
      |> Enum.filter(&matches?(&1, normalized_query))
      |> Enum.take(if(normalized_query == "", do: 6, else: 8))

    assign(socket, :provider_results, results)
  end

  defp matches?(provider, ""), do: provider.preferred

  defp matches?(provider, query) do
    provider.name |> String.downcase() |> String.contains?(query) or
      provider.id |> Atom.to_string() |> String.contains?(query)
  end

  defp scan_options, do: Application.get_env(:jidoka, :onboarding_scan_options, [])
  defp verify_options, do: Application.get_env(:jidoka, :onboarding_verify_options, [])

  defp assign_initial_state(socket, snapshot) do
    {:ok, guide_agent} = GuideAgent.from_snapshot(snapshot)

    socket
    |> assign(:page_title, "Start your agent")
    |> assign(:snapshot, snapshot)
    |> assign(:scan_result, nil)
    |> assign(:selected_provider, nil)
    |> assign(:agent_form, agent_form(snapshot.agent_name))
    |> assign(:search_form, search_form())
    |> assign(:provider_form, provider_form())
    |> put_guide(guide_agent)
  end

  defp reconcile_guide(socket, %Snapshot{} = snapshot) do
    transition_guide(socket, :reconcile, %{phase: snapshot.phase})
  end

  defp transition_guide(socket, event, data \\ %{}) do
    case GuideAgent.transition(socket.assigns.guide_agent, event, data) do
      {:ok, guide_agent, []} ->
        put_guide(socket, guide_agent)

      {:error, reason} ->
        Logger.error("Onboarding guide transition failed: #{inspect(reason)}")
        set_guide_error(socket, :state_unavailable)
    end
  end

  defp set_guide_error(socket, error) do
    case Jido.Agent.set(socket.assigns.guide_agent, activity: :idle, error: error) do
      {:ok, guide_agent} -> put_guide(socket, guide_agent)
      {:error, _reason} -> socket
    end
  end

  defp put_guide(socket, guide_agent) do
    socket
    |> assign(:guide_agent, guide_agent)
    |> assign(:guide, guide_agent.state)
  end

  defp agent_form(name), do: to_form(%{"name" => name}, as: :agent)
  defp search_form(query \\ ""), do: to_form(%{"query" => query}, as: :search)

  defp provider_form(provider \\ nil) do
    provider_id = if provider, do: Atom.to_string(provider.id), else: ""
    to_form(%{"provider" => provider_id, "api_key" => ""}, as: :connection)
  end

  defp scan_authorized?(socket) do
    Onboarding.access(:scan, socket.assigns[:current_user]) == :allow
  end

  defp owner_authorized?(socket) do
    Onboarding.access(:owner_mutation, socket.assigns[:current_user]) == :allow
  end

  defp denied(socket) do
    {:noreply, put_flash(socket, :error, "The owner must sign in to make this change.")}
  end

  defp finish_error(:timeout), do: :connection_timeout
  defp finish_error(:rate_limited), do: :connection_rate_limited
  defp finish_error(:incompatible_model), do: :connection_incompatible
  defp finish_error(_reason), do: :connection_unavailable

  defp fallback_snapshot do
    %Snapshot{phase: :welcome, agent_name: "Jido", owner_registered?: false}
  end

  defp finding_groups(findings) do
    [:provider, :local_model_server, :harness]
    |> Enum.map(fn kind ->
      kind
      |> finding_group(Enum.filter(findings, &(&1.kind == kind)))
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp finding_group(_kind, []), do: nil

  defp finding_group(:provider, findings) do
    count = length(findings)

    %{
      id: "providers",
      title: "#{count} #{plural(count, "provider")} ready",
      detail: summary_names(findings)
    }
  end

  defp finding_group(:harness, findings) do
    count = length(findings)

    %{
      id: "harnesses",
      title: "#{count} coding #{plural(count, "harness", "harnesses")} detected",
      detail: summary_names(findings)
    }
  end

  defp finding_group(:local_model_server, findings) do
    ready = Enum.filter(findings, &(&1.status == :ready))
    model_count = Enum.sum(Enum.map(ready, & &1.model_count))

    %{
      id: "local-models",
      title: local_model_title(model_count),
      detail: summary_names(if(ready == [], do: findings, else: ready))
    }
  end

  defp local_model_title(0), do: "Local model servers checked"
  defp local_model_title(1), do: "1 local model found"
  defp local_model_title(count), do: "#{count} local models found"

  defp summary_names(findings) do
    names = Enum.map(findings, & &1.name)
    shown = names |> Enum.take(3) |> Enum.join(", ")

    case length(names) - 3 do
      remaining when remaining > 0 -> "#{shown}, +#{remaining} more"
      _remaining -> shown
    end
  end

  defp plural(1, singular, _plural), do: singular
  defp plural(_count, _singular, plural), do: plural
  defp plural(count, singular), do: plural(count, singular, singular <> "s")

  defp workflow_error_text(:state_unavailable),
    do: "Setup state is unavailable. Restart Jidoka and try again."

  defp workflow_error_text(:scan_failed),
    do: "I could not finish the system check. You can try it again."

  defp workflow_error_text(:connection_timeout),
    do: "The model did not answer in time. Check the connection and retry."

  defp workflow_error_text(:connection_rate_limited),
    do: "The provider is busy or rate limited. Wait a moment and retry."

  defp workflow_error_text(:connection_incompatible),
    do: "This model does not meet the chat requirements. Check the provider and retry."

  defp workflow_error_text(:connection_unavailable),
    do: "I could not verify this model. Check the provider and retry."

  defp workflow_error_text(_error), do: "Setup needs attention before it can continue."
end
