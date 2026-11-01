defmodule JidokaWeb.OnboardingLive do
  use JidokaWeb, :live_view

  require Logger

  import JidokaWeb.AgentWorkbenchLive.Components, only: [agent_mark: 1]

  alias Jido.Chat.Message
  alias Jidoka.{Inference, Onboarding}
  alias Jidoka.Onboarding.{GuideAgent, ScanResult, Snapshot}

  @minimum_scan_time 4_800
  @message_delay 1_200

  @impl true
  def mount(_params, _session, socket) do
    case Onboarding.guide() do
      {:ok, guide_agent} ->
        socket =
          socket
          |> assign_initial_state(guide_agent)
          |> refresh_access()
          |> load_providers("")
          |> resume_workflow()

        {:ok, socket}

      {:error, _reason} ->
        {:ok, guide_agent} = GuideAgent.new(error: :state_unavailable)

        {:ok,
         socket
         |> assign_initial_state(guide_agent)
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
           |> refresh_guide()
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

  def handle_event("toggle-finding", %{"finding" => finding_id}, socket) do
    open_findings =
      if MapSet.member?(socket.assigns.open_findings, finding_id),
        do: MapSet.delete(socket.assigns.open_findings, finding_id),
        else: MapSet.put(socket.assigns.open_findings, finding_id)

    {:noreply, assign(socket, :open_findings, open_findings)}
  end

  def handle_event("preview-model", %{"model" => model_id}, socket) do
    with true <- scan_authorized?(socket),
         %{} <- model_choice_connection(socket, model_id) do
      {:noreply, assign(socket, :model_choice_id, model_id)}
    else
      false -> denied(socket)
      nil -> {:noreply, put_flash(socket, :error, "Choose a model from this system scan.")}
    end
  end

  def handle_event("choose-model", %{"model" => model_id}, socket) do
    with true <- scan_authorized?(socket),
         %{} = connection <- model_choice_connection(socket, model_id),
         {:ok, snapshot} <- Onboarding.choose_connection(connection) do
      socket =
        socket
        |> assign(:snapshot, snapshot)
        |> assign(:model_choice_id, model_id)
        |> assign(:owner_form, owner_form(snapshot))
        |> refresh_guide()

      if socket.assigns.owner?,
        do: {:noreply, start_finish(socket)},
        else: {:noreply, socket}
    else
      false ->
        denied(socket)

      nil ->
        {:noreply, put_flash(socket, :error, "Choose a model from this system scan.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Jidoka could not save this model.")}
    end
  end

  def handle_event("send-onboarding-message", %{"chat" => %{"input" => input}}, socket) do
    input = String.trim(input)

    cond do
      not owner_authorized?(socket) ->
        denied(socket)

      not socket.assigns.chat_ready? ->
        {:noreply, put_flash(socket, :error, "Wait for the Agent to join the chat.")}

      input == "" ->
        {:noreply,
         socket
         |> assign(:chat_form, chat_form(input))
         |> put_flash(:error, "Write a message before you send it.")}

      socket.assigns.chat_sending? ->
        {:noreply, put_flash(socket, :error, "Wait for the current response.")}

      true ->
        owner = socket.assigns.current_user
        room_id = socket.assigns.chat_room.id

        {:noreply,
         socket
         |> assign(:chat_sending?, true)
         |> assign(:chat_form, chat_form())
         |> start_async(:send_onboarding_message, fn ->
           Jidoka.Chat.post_message(owner, room_id, input)
         end)}
    end
  end

  def handle_event("complete-onboarding", _params, socket) do
    if owner_authorized?(socket) and socket.assigns.chat_ready? do
      case Onboarding.complete() do
        {:ok, _snapshot} ->
          {:noreply, push_navigate(socket, to: ~p"/agents")}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Jidoka could not finish setup.")}
      end
    else
      denied(socket)
    end
  end

  def handle_event("import-environment-keys", _params, socket) do
    if owner_authorized?(socket) do
      case Inference.import_environment_credentials() do
        {:ok, imported} ->
          {:noreply,
           socket
           |> assign(:vault_imported_count, length(imported))
           |> load_providers("")
           |> put_flash(:info, imported_keys_message(imported))}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Jidoka could not import all environment keys.")}
      end
    else
      denied(socket)
    end
  end

  def handle_event("change-provider", _params, socket) do
    if owner_authorized?(socket) do
      case Onboarding.reset_connection() do
        {:ok, snapshot} ->
          {:noreply,
           socket
           |> assign(:snapshot, snapshot)
           |> assign(:selected_provider, nil)
           |> refresh_guide()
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
      case Inference.fetch_provider(provider_id) do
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
         {:ok, provider} <- Inference.fetch_provider(provider_id),
         :ok <- Inference.put_provider_credential(provider.id, api_key) do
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
  def handle_async(:scan_system, {:ok, {token, outcome}}, socket) do
    {:noreply, defer_scan_outcome(socket, token, outcome)}
  end

  def handle_async(:scan_system, {:exit, _reason}, socket) do
    {:noreply, defer_scan_outcome(socket, socket.assigns.scan_token, {:error, :scan_failed})}
  end

  def handle_async(
        :finish_setup,
        {:ok, {:ok, %{snapshot: %Snapshot{} = snapshot, chat: chat}}},
        socket
      ) do
    {:noreply,
     socket
     |> assign(:snapshot, snapshot)
     |> assign(:chat_ready?, true)
     |> assign(:chat_room, chat.room)
     |> assign(:chat_messages, chat.messages)
     |> assign(:chat_sending?, false)
     |> refresh_guide()
     |> refresh_access()}
  end

  def handle_async(:finish_setup, {:ok, {:error, reason}}, socket) do
    Logger.error("Onboarding Agent handoff failed: #{inspect(reason)}")
    error = finish_error(reason)
    _result = Onboarding.fail_finish(error)

    {:noreply, refresh_guide(socket)}
  end

  def handle_async(:finish_setup, {:exit, _reason}, socket) do
    Logger.error("Onboarding Agent handoff exited before it completed")
    _result = Onboarding.fail_finish(:connection_unavailable)

    {:noreply, refresh_guide(socket)}
  end

  def handle_async(:send_onboarding_message, {:ok, {:ok, _result}}, socket) do
    {:noreply, refresh_chat(socket)}
  end

  def handle_async(
        :send_onboarding_message,
        {:ok, {:error, {:agent_reply_failed, _agent_id, _reason}}},
        socket
      ) do
    {:noreply,
     socket
     |> refresh_chat()
     |> put_flash(:error, "Your message was saved, but the Agent could not answer.")}
  end

  def handle_async(:send_onboarding_message, {:ok, {:error, _reason}}, socket) do
    {:noreply,
     socket
     |> assign(:chat_sending?, false)
     |> put_flash(:error, "The Agent could not answer. Try again.")}
  end

  def handle_async(:send_onboarding_message, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:chat_sending?, false)
     |> put_flash(:error, "The Agent could not answer. Try again.")}
  end

  @impl true
  def handle_info({:present_scan_outcome, token, outcome}, socket) do
    {:noreply, present_scan_outcome(socket, token, outcome)}
  end

  def handle_info({:show_scan_progress, token}, socket) do
    {:noreply, show_scan_progress(socket, token)}
  end

  def handle_info({:advance_presentation, token, stage}, socket) do
    {:noreply, advance_presentation(socket, token, stage)}
  end

  defp resume_workflow(socket) do
    if connected?(socket) do
      case {socket.assigns.snapshot, socket.assigns.owner?, socket.assigns.can_scan?} do
        {%Snapshot{phase: :welcome, started_at: %DateTime{}}, _owner?, true} ->
          start_scan(socket)

        {%Snapshot{phase: :owner_required, connection_confirmed_at: nil}, _owner?, true} ->
          start_scan(socket)

        {%Snapshot{phase: :provisioning, connection_confirmed_at: %DateTime{}}, true, _can_scan?} ->
          start_finish(socket)

        {%Snapshot{phase: :provisioning, connection_verified_at: %DateTime{}}, true, _can_scan?} ->
          start_finish(socket)

        {%Snapshot{phase: :provisioning}, true, true} ->
          start_scan(socket)

        {_snapshot, _owner?, _can_scan?} ->
          socket
      end
    else
      socket
    end
  end

  defp start_scan(%{assigns: %{snapshot: %Snapshot{started_at: %DateTime{}}}} = socket) do
    scan_start =
      if socket.assigns.guide.activity == :scanning,
        do: {:ok, socket.assigns.snapshot},
        else: Onboarding.begin_scan()

    case scan_start do
      {:ok, snapshot} ->
        token = System.unique_integer([:positive, :monotonic])

        socket
        |> assign(:snapshot, snapshot)
        |> refresh_guide()
        |> assign(:scan_started_at, System.monotonic_time(:millisecond))
        |> assign(:scan_token, token)
        |> assign(:scan_result, nil)
        |> assign(:presentation_stage, 0)
        |> schedule_scan_progress(token)
        |> start_async(:scan_system, fn -> {token, Onboarding.scan(scan_options())} end)

      {:error, _reason} ->
        set_guide_error(socket, :state_unavailable)
    end
  end

  defp start_scan(socket), do: socket

  defp start_finish(socket) do
    case Onboarding.begin_finish() do
      {:ok, snapshot} ->
        socket
        |> assign(:snapshot, snapshot)
        |> refresh_guide()
        |> start_async(:finish_setup, fn ->
          with {:ok, snapshot} <- Onboarding.verify_connection(verify_options()),
               {:ok, chat} <- Onboarding.start_agent_chat() do
            {:ok, %{snapshot: snapshot, chat: chat}}
          end
        end)

      {:error, _reason} ->
        set_guide_error(socket, :state_unavailable)
    end
  end

  defp refresh_access(socket) do
    user = socket.assigns[:current_user]

    socket
    |> assign(:owner?, Onboarding.access(:owner_mutation, user) == :allow)
    |> assign(:can_scan?, Onboarding.access(:scan, user) == :allow)
  end

  defp load_providers(%{assigns: %{owner?: false}} = socket, _query) do
    statuses = Inference.provider_statuses()

    socket
    |> assign(:environment_provider_count, environment_provider_count(statuses))
    |> assign(:provider_results, [])
  end

  defp load_providers(socket, query) do
    providers = Inference.provider_statuses()
    normalized_query = query |> String.trim() |> String.downcase()

    results =
      providers
      |> Enum.filter(&matches?(&1, normalized_query))
      |> Enum.take(if(normalized_query == "", do: 6, else: 8))

    socket
    |> assign(:environment_provider_count, environment_provider_count(providers))
    |> assign(:provider_results, results)
  end

  defp matches?(provider, ""), do: provider.preferred

  defp matches?(provider, query) do
    provider.name |> String.downcase() |> String.contains?(query) or
      provider.id |> Atom.to_string() |> String.contains?(query)
  end

  defp environment_provider_count(providers) do
    Enum.count(providers, &(&1.source == :environment))
  end

  defp scan_model(%ScanResult{models: models}, model_id) do
    Enum.find(models, &(&1.id == model_id))
  end

  defp scan_model(_scan_result, _model_id), do: nil

  defp model_choice_connection(socket, model_id) do
    case scan_model(socket.assigns.scan_result, model_id) do
      %{id: id, provider: provider, source: source} ->
        %{model: id, provider: provider, source: source}

      nil ->
        case socket.assigns.snapshot.connection do
          %{model: ^model_id} = connection -> connection
          _connection -> nil
        end
    end
  end

  defp imported_keys_message([]), do: "No environment keys needed import."
  defp imported_keys_message([_provider]), do: "Imported 1 key into the encrypted Jidoka vault."

  defp imported_keys_message(providers) do
    "Imported #{length(providers)} keys into the encrypted Jidoka vault."
  end

  defp scan_options, do: Application.get_env(:jidoka, :onboarding_scan_options, [])
  defp verify_options, do: Application.get_env(:jidoka, :onboarding_verify_options, [])

  defp minimum_scan_time do
    Application.get_env(:jidoka, :onboarding_minimum_scan_time, @minimum_scan_time)
  end

  defp message_delay do
    Application.get_env(:jidoka, :onboarding_message_delay, @message_delay)
  end

  defp assign_initial_state(socket, guide_agent) do
    snapshot = GuideAgent.snapshot(guide_agent)

    socket
    |> assign(:page_title, "Welcome to Jidoka")
    |> assign(:snapshot, snapshot)
    |> assign(:scan_result, nil)
    |> assign(:model_choice_id, get_in(snapshot.connection, [:model]))
    |> assign(:scan_started_at, nil)
    |> assign(:scan_token, nil)
    |> assign(:presentation_stage, initial_presentation_stage(snapshot))
    |> assign(:environment_provider_count, 0)
    |> assign(:vault_imported_count, nil)
    |> assign(:open_findings, MapSet.new())
    |> assign(:selected_provider, nil)
    |> assign(:agent_form, agent_form(snapshot.agent_name))
    |> assign(:owner_form, owner_form(snapshot))
    |> assign(:search_form, search_form())
    |> assign(:provider_form, provider_form())
    |> assign(:chat_form, chat_form())
    |> assign(:chat_messages, [])
    |> assign(:chat_ready?, false)
    |> assign(:chat_room, nil)
    |> assign(:chat_sending?, false)
    |> put_guide(guide_agent)
  end

  defp defer_scan_outcome(socket, token, outcome) do
    elapsed = System.monotonic_time(:millisecond) - socket.assigns.scan_started_at
    delay = max(minimum_scan_time() - elapsed, 0)

    if delay == 0 do
      present_scan_outcome(socket, token, outcome)
    else
      Process.send_after(self(), {:present_scan_outcome, token, outcome}, delay)
      socket
    end
  end

  defp present_scan_outcome(%{assigns: %{scan_token: token}} = socket, token, outcome) do
    case outcome do
      {:ok, %ScanResult{} = result} ->
        socket
        |> assign(:snapshot, result.snapshot)
        |> assign(:scan_result, result)
        |> assign(:model_choice_id, default_model_choice(result))
        |> refresh_guide()
        |> refresh_access()
        |> load_providers("")
        |> start_result_presentation(token)

      {:error, _reason} ->
        refresh_guide(socket)
    end
  end

  defp present_scan_outcome(socket, _stale_token, _outcome), do: socket

  defp schedule_scan_progress(socket, token) do
    case message_delay() do
      0 ->
        assign(socket, :presentation_stage, 1)

      delay ->
        Process.send_after(self(), {:show_scan_progress, token}, delay)
        socket
    end
  end

  defp show_scan_progress(%{assigns: %{scan_token: token}} = socket, token) do
    assign(socket, :presentation_stage, max(socket.assigns.presentation_stage, 1))
  end

  defp show_scan_progress(socket, _stale_token), do: socket

  defp start_result_presentation(socket, token) do
    socket = assign(socket, :presentation_stage, 2)

    case message_delay() do
      0 ->
        assign(socket, :presentation_stage, 3)

      delay ->
        Process.send_after(self(), {:advance_presentation, token, 3}, delay)
        socket
    end
  end

  defp advance_presentation(
         %{assigns: %{scan_token: token, presentation_stage: current}} = socket,
         token,
         stage
       )
       when stage > current do
    assign(socket, :presentation_stage, stage)
  end

  defp advance_presentation(socket, _stale_token, _stage), do: socket

  defp initial_presentation_stage(%Snapshot{scan_completed_at: %DateTime{}}), do: 3
  defp initial_presentation_stage(_snapshot), do: 0

  defp set_guide_error(socket, error) do
    opts = [id: socket.assigns.guide_agent.id, error: error]

    case GuideAgent.new(opts) do
      {:ok, guide_agent} -> put_guide(socket, guide_agent)
      {:error, _reason} -> socket
    end
  end

  defp refresh_guide(socket) do
    case Onboarding.guide() do
      {:ok, guide_agent} ->
        socket
        |> assign(:snapshot, GuideAgent.snapshot(guide_agent))
        |> put_guide(guide_agent)

      {:error, _reason} ->
        set_guide_error(socket, :state_unavailable)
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

  defp chat_form(input \\ ""), do: to_form(%{"input" => input}, as: :chat)

  defp owner_form(snapshot) do
    to_form(
      %{"name" => snapshot.owner_name || "", "email" => snapshot.owner_email || ""},
      as: :owner
    )
  end

  defp refresh_chat(socket) do
    case Jidoka.Chat.list_messages(socket.assigns.current_user, socket.assigns.chat_room.id) do
      {:ok, messages} ->
        socket
        |> assign(:chat_messages, messages)
        |> assign(:chat_sending?, false)

      {:error, _reason} ->
        socket
        |> assign(:chat_sending?, false)
        |> put_flash(:error, "The chat history is unavailable.")
    end
  end

  defp chat_message_text(%Message{} = message), do: Message.fallback_text(message)

  defp chat_actor_name(%Message{actor: %{kind: :human}}), do: "You"
  defp chat_actor_name(%Message{actor: %{display_name: name}}) when is_binary(name), do: name
  defp chat_actor_name(%Message{actor: %{id: id}}), do: id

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

  defp finding_groups(findings, models) do
    [:provider, :local_model_server, :harness]
    |> Enum.map(fn kind ->
      kind
      |> finding_group(Enum.filter(findings, &(&1.kind == kind)), models)
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp finding_group(_kind, [], _models), do: nil

  defp finding_group(:provider, findings, models) do
    count = length(findings)

    %{
      id: "providers",
      title: "#{count} #{plural(count, "provider connection")}",
      detail: "Provider access is ready.",
      items:
        Enum.map(findings, fn finding ->
          %{
            id: finding.id,
            name: finding.name,
            detail: provider_source_text(finding.source),
            models: models_for_finding(models, finding.id)
          }
        end)
    }
  end

  defp finding_group(:harness, findings, _models) do
    count = length(findings)

    %{
      id: "harnesses",
      title: "#{count} coding #{plural(count, "harness", "harnesses")} detected",
      detail: "Agent tools found on this system.",
      items:
        Enum.map(findings, fn finding ->
          %{
            id: finding.id,
            name: finding.name,
            detail: harness_status_text(finding.status),
            models: []
          }
        end)
    }
  end

  defp finding_group(:local_model_server, findings, models) do
    ready = Enum.filter(findings, &(&1.status == :ready))
    model_count = Enum.sum(Enum.map(ready, & &1.model_count))

    %{
      id: "local-models",
      title: local_model_title(model_count),
      detail: "Local model servers checked.",
      items:
        Enum.map(findings, fn finding ->
          %{
            id: finding.id,
            name: finding.name,
            detail: local_model_status_text(finding),
            models: models_for_finding(models, finding.id)
          }
        end)
    }
  end

  defp models_for_finding(models, finding_id) do
    provider = Atom.to_string(finding_id)
    Enum.filter(models, &(&1.provider == provider))
  end

  defp model_picker_groups(scan_result, snapshot) do
    models = model_picker_models(scan_result, snapshot)
    recommendation_id = recommendation_id(scan_result)
    {recommended, other} = Enum.split_with(models, &(&1.id == recommendation_id))
    {local, connected} = Enum.split_with(other, &(&1.source == :local))

    [
      {"Recommended", recommended},
      {"Connected providers", connected},
      {"Local models", local}
    ]
    |> Enum.reject(fn {_label, choices} -> choices == [] end)
  end

  defp model_picker_models(%ScanResult{models: models}, snapshot) do
    add_current_model(models, snapshot)
  end

  defp model_picker_models(_scan_result, snapshot), do: add_current_model([], snapshot)

  defp add_current_model(models, %{connection: connection}) when is_map(connection) do
    current = %{
      id: connection.model,
      provider: connection.provider,
      source: connection.source
    }

    [current | models]
    |> Enum.uniq_by(& &1.id)
    |> Enum.sort_by(&{&1.source == :local, &1.provider, &1.id})
  end

  defp add_current_model(models, _snapshot), do: models

  defp selected_model(scan_result, snapshot, model_id) do
    Enum.find(model_picker_models(scan_result, snapshot), &(&1.id == model_id))
  end

  defp model_picker_available?(scan_result, snapshot) do
    model_picker_models(scan_result, snapshot) != []
  end

  defp default_model_choice(%ScanResult{} = result) do
    get_in(result.snapshot.connection, [:model]) ||
      recommendation_id(result) ||
      get_in(List.first(result.models), [:id])
  end

  defp model_option_text(model, scan_result) do
    name = String.replace_prefix(model.id, model.provider <> ":", "")

    if model.id == recommendation_id(scan_result),
      do: name <> " — Recommended",
      else: name <> " — " <> provider_label(model.provider)
  end

  defp recommendation_id(%ScanResult{recommendation: %{model: model}}), do: model
  defp recommendation_id(_scan_result), do: nil

  defp model_recommended?(model, scan_result),
    do: model.id == recommendation_id(scan_result)

  defp provider_label("openai"), do: "OpenAI"
  defp provider_label("openrouter"), do: "OpenRouter"
  defp provider_label("xai"), do: "xAI"
  defp provider_label("lmstudio"), do: "LM Studio"
  defp provider_label("vllm"), do: "vLLM"

  defp provider_label(provider) do
    provider
    |> String.replace("_", " ")
    |> String.split()
    |> Enum.map_join(" ", &String.capitalize/1)
  end

  defp model_source_label(:stored), do: "Jidoka vault"
  defp model_source_label(:environment), do: "Environment"
  defp model_source_label(:local), do: "Local model server"
  defp model_source_label(_source), do: "Detected connection"

  defp model_choice_label(%ScanResult{recommendation: %{model: model}}, %{model: model}),
    do: "Best match"

  defp model_choice_label(_scan_result, _connection), do: "Selected model"

  defp local_model_title(0), do: "Local model servers checked"
  defp local_model_title(1), do: "1 local model found"
  defp local_model_title(count), do: "#{count} local models found"

  defp provider_source_text(:stored), do: "Jidoka vault"
  defp provider_source_text(:environment), do: "Process environment"
  defp provider_source_text(_source), do: "Provider configuration detected"

  defp harness_status_text(:ready), do: "Installed and ready"
  defp harness_status_text(:detected), do: "Installed, but not ready"
  defp harness_status_text(_status), do: "Detected"

  defp local_model_status_text(%{status: :ready, model_count: 1}),
    do: "Answered with 1 model"

  defp local_model_status_text(%{status: :ready, model_count: count}),
    do: "Answered with #{count} models"

  defp local_model_status_text(_finding), do: "No model endpoint answered"

  defp no_model_found?(scan_result, snapshot, guide) do
    guide.activity == :idle and is_nil(guide.error) and is_nil(snapshot.connection) and
      match?(%DateTime{}, snapshot.scan_completed_at) and
      not model_picker_available?(scan_result, snapshot)
  end

  defp guide_status(%{activity: :scanning}, _snapshot), do: "Finding a model"
  defp guide_status(%{activity: :finishing}, _snapshot), do: "Starting up"

  defp guide_status(_guide, %Snapshot{connection: connection}) when not is_nil(connection),
    do: "Model ready"

  defp guide_status(_guide, _snapshot), do: "Connecting a model"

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
