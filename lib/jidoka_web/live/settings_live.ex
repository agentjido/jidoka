defmodule JidokaWeb.SettingsLive do
  @moduledoc false

  use JidokaWeb, :live_view

  alias Jidoka.UI
  alias JidokaLink.BrowserAuth
  alias JidokaWeb.HostAuth

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Link.system(:subscribe_to_upgrades)

    socket =
      socket
      |> assign(:page_title, "Models")
      |> assign(
        :local_model_servers,
        Link.inference({:scan, [mode: :local, refresh?: false]}).local_servers
      )
      |> assign(:scanning, connected?(socket))
      |> assign(:alias_form, alias_form())
      |> assign(:link_credential_form, link_credential_form(%{"transport" => "mcp"}))
      |> assign(:link_credential_token, nil)
      |> assign(:link_grants, Link.authentication({:link_grants, "mcp"}))
      |> assign(:sign_in_providers, sign_in_providers(socket))
      |> assign(:connection_form, to_form(%{}, as: :connection))
      |> load_connections()
      |> load_link_credentials()
      |> load_aliases()
      |> load_credentials()
      |> load_upgrade_status()
      |> load_agent_schedules()

    socket = if connected?(socket), do: start_scan(socket), else: socket
    {:ok, socket}
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, default: nil
  attr :rest, :global
  slot :actions
  slot :inner_block, required: true

  def settings_section(assigns) do
    ~H"""
    <UI.Layout.panel
      id={@id}
      class="jidoka-settings-section"
      aria-labelledby={@id <> "-title"}
      {@rest}
    >
      <div class="jidoka-stack">
        <header class="jidoka-settings-section__header">
          <div>
            <h2 id={@id <> "-title"}>{@title}</h2>
            <p :if={@description}>{@description}</p>
          </div>
          <div :if={@actions != []} class="jidoka-actions">{render_slot(@actions)}</div>
        </header>
        {render_slot(@inner_block)}
      </div>
    </UI.Layout.panel>
    """
  end

  attr :provider, :map, required: true

  def provider_card(assigns) do
    ~H"""
    <UI.Layout.panel
      id={"provider-#{@provider.id}"}
      surface="well"
      class="jidoka-settings-provider"
      aria-labelledby={"provider-#{@provider.id}-title"}
    >
      <div class="jidoka-stack">
        <header class="jidoka-settings-section__header">
          <div>
            <h3 id={"provider-#{@provider.id}-title"}>{@provider.name}</h3>
            <code :if={@provider.env_var}>{@provider.env_var}</code>
          </div>
          <UI.Badge.badge tone={status_class(@provider.source)}>
            {status_label(@provider.source)}
          </UI.Badge.badge>
        </header>

        <form
          :if={@provider.source != :environment}
          id={"provider-#{@provider.id}-form"}
          class="jidoka-stack"
          phx-submit="save-credential"
          autocomplete="off"
        >
          <input type="hidden" name="provider" value={@provider.id} />
          <.input
            id={"provider-#{@provider.id}-key"}
            type="password"
            name="api_key"
            value=""
            label={if @provider.source == :stored, do: "Replacement key", else: "API key or token"}
            required
            autocomplete="new-password"
            spellcheck="false"
            placeholder="Enter key"
          />
          <div class="jidoka-actions">
            <UI.Button.button type="submit">
              {if @provider.source == :stored, do: "Replace key", else: "Save key"}
            </UI.Button.button>
            <UI.Button.button
              :if={@provider.source == :stored}
              variant="danger-outline"
              phx-click="remove-credential"
              phx-value-provider={@provider.id}
              data-confirm={"Remove the saved #{@provider.name} key?"}
            >
              Remove
            </UI.Button.button>
          </div>
        </form>
      </div>
    </UI.Layout.panel>
    """
  end

  @impl true
  def handle_event("change-link-credential", %{"link_credential" => params}, socket) do
    {:noreply,
     assign(socket,
       link_credential_form: link_credential_form(params),
       link_grants: Link.authentication({:link_grants, params["transport"]})
     )}
  end

  def handle_event(
        "set-agent-schedule",
        %{"agent" => agent, "schedule" => schedule, "enabled" => enabled, "version" => value},
        socket
      )
      when enabled in ["true", "false"] do
    with true <- current_owner?(socket),
         {version, ""} <- Integer.parse(value),
         :ok <-
           Link.agents(
             {:set_schedule, socket.assigns.current_scope.user, agent, schedule,
              enabled == "true", version}
           ) do
      {:noreply, load_agent_schedules(socket)}
    else
      {:error, :schedule_changed} ->
        {:noreply,
         socket
         |> load_agent_schedules()
         |> put_flash(:error, "The Agent revision changed. Review the current schedule.")}

      _reason ->
        {:noreply, put_flash(socket, :error, "Could not update the schedule.")}
    end
  end

  def handle_event("issue-link-credential", %{"link_credential" => params}, socket) do
    with true <- current_owner?(socket),
         {:ok, grants} <- parse_grants(params["grants"]),
         input <- Map.put(params, "grants", grants),
         {:ok, credential} <-
           Link.authentication({:issue_link_credential, socket.assigns.current_scope, input}) do
      {:noreply,
       socket
       |> assign(:link_credential_token, credential.token)
       |> load_link_credentials()}
    else
      _other ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Could not issue the Link credential. Check the grants and your sign-in."
         )}
    end
  end

  def handle_event("hide-link-credential", _params, socket),
    do: {:noreply, assign(socket, :link_credential_token, nil)}

  def handle_event("revoke-link-credential", %{"id" => id}, socket) do
    with true <- current_owner?(socket),
         :ok <- Link.authentication({:revoke_link_credential, socket.assigns.current_scope, id}) do
      {:noreply,
       socket
       |> assign(:link_credential_token, nil)
       |> load_link_credentials()
       |> put_flash(:info, "Link credential revoked.")}
    else
      _other -> {:noreply, put_flash(socket, :error, "Could not revoke the Link credential.")}
    end
  end

  def handle_event(
        "set-automatic-upgrade-checks",
        %{"upgrades" => %{"automatic" => value}},
        %{assigns: %{current_scope: %{user: %{id: id}}}} = socket
      )
      when is_binary(id) and value in ["true", "false"] do
    case Link.system({:set_automatic_upgrade_checks, value == "true"}) do
      :ok ->
        {:noreply, load_upgrade_status(socket)}

      {:error, _reason} ->
        {:noreply,
         socket |> load_upgrade_status() |> put_flash(:error, "Could not save update settings.")}
    end
  end

  def handle_event(
        "check-for-upgrade",
        _params,
        %{assigns: %{current_scope: %{user: %{id: id}}}} = socket
      )
      when is_binary(id) do
    case Link.system(:check_for_upgrade) do
      :ok ->
        {:noreply, load_upgrade_status(socket)}

      {:error, :cooldown} ->
        {:noreply, put_flash(socket, :info, "Wait one minute before checking again.")}

      {:error, :rate_limited} ->
        {:noreply, put_flash(socket, :info, "GitHub limited checks. Try again later.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Could not check for updates.")}
    end
  end

  def handle_event("create-connection", %{"connection" => attrs}, socket) do
    case Link.inference({:create_connection, socket.assigns.current_scope.user, attrs}) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:connection_form, to_form(%{}, as: :connection))
         |> load_connections()
         |> put_flash(:info, "Account saved. Select it in the Agent editor.")}

      {:error, reason} ->
        message =
          if reason == :invalid_inference_connection,
            do: "Enter a name, a model with its provider, and an API key.",
            else: "Could not save the account."

        form = to_form(Map.take(attrs, ["name", "model"]), as: :connection)
        {:noreply, socket |> assign(:connection_form, form) |> put_flash(:error, message)}
    end
  end

  def handle_event(
        "rotate-connection",
        %{"replacement" => %{"id" => id, "api_key" => key}},
        socket
      ) do
    case Link.inference({:rotate_connection, socket.assigns.current_scope.user, id, key}) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load_connections()
         |> put_flash(:info, "Key replaced. The next request will use it.")}

      _ ->
        {:noreply, put_flash(socket, :error, "Could not replace the key.")}
    end
  end

  def handle_event("revoke-connection", %{"id" => id}, socket) do
    case Link.inference({:revoke_connection, socket.assigns.current_scope.user, id}) do
      :ok -> {:noreply, socket |> load_connections() |> put_flash(:info, "Account revoked.")}
      _ -> {:noreply, put_flash(socket, :error, "Could not revoke the account.")}
    end
  end

  def handle_event("save-credential", %{"api_key" => api_key, "provider" => provider}, socket) do
    case Link.inference({:put_credential, provider, api_key}) do
      :ok ->
        {:noreply,
         socket
         |> load_credentials()
         |> put_flash(:info, "Provider key saved.")}

      {:error, :empty_api_key} ->
        {:noreply, put_flash(socket, :error, "Enter a provider key.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Jidoka could not save the provider key.")}
    end
  end

  def handle_event("remove-credential", %{"provider" => provider}, socket) do
    case Link.inference({:delete_credential, provider}) do
      :ok ->
        {:noreply,
         socket
         |> load_credentials()
         |> put_flash(:info, "Provider key removed.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Jidoka could not remove the provider key.")}
    end
  end

  def handle_event(
        "save-model-alias",
        %{"model_alias" => %{"name" => name, "model" => model} = params},
        socket
      ) do
    case Link.inference({:put_alias, name, model}) do
      :ok ->
        {:noreply,
         socket
         |> assign(:alias_form, alias_form())
         |> load_aliases()
         |> put_flash(:info, "Model alias saved.")}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:alias_form, alias_form(params))
         |> put_flash(:error, alias_error(reason))}
    end
  end

  def handle_event("remove-model-alias", %{"name" => name}, socket) do
    case Link.inference({:delete_alias, name}) do
      :ok ->
        {:noreply, socket |> load_aliases() |> put_flash(:info, "Model alias removed.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Jidoka could not remove the model alias.")}
    end
  end

  def handle_event("save-dictation-model", %{"dictation" => %{"model" => model}}, socket) do
    with true <- current_owner?(socket),
         :ok <- Link.inference({:configure_dictation, model}) do
      {:noreply, socket |> load_dictation() |> put_flash(:info, "Dictation settings saved.")}
    else
      _other ->
        {:noreply, put_flash(socket, :error, "Select an available transcription model.")}
    end
  end

  def handle_event("rescan-local-models", _params, socket) do
    {:noreply, start_scan(socket)}
  end

  @impl true
  def handle_async(:scan_local_models, {:ok, servers}, socket) do
    {:noreply,
     socket
     |> assign(:local_model_servers, servers)
     |> assign(:scanning, false)}
  end

  def handle_async(:scan_local_models, {:exit, _reason}, socket) do
    {:noreply, assign(socket, :scanning, false)}
  end

  @impl true
  def handle_info(:upgrade_status_changed, socket), do: {:noreply, load_upgrade_status(socket)}

  defp load_upgrade_status(socket) do
    status = Link.system(:upgrade_status)
    form = to_form(%{"automatic" => to_string(status.automatic?)}, as: :upgrades)
    assign(socket, upgrade_status: status, upgrade_form: form)
  end

  defp load_connections(socket) do
    {rows, error?} =
      case Link.inference({:connections, socket.assigns.current_scope.user}) do
        {:ok, accounts} ->
          rows =
            for account <- accounts do
              Map.put(account, :form, to_form(%{"id" => account.id}, as: :replacement))
            end

          {rows, false}

        _ ->
          {[], true}
      end

    socket
    |> assign(:connection_error?, error?)
    |> stream(:connections, rows,
      reset: true,
      dom_id: &String.replace(&1.id, "owner:", "account-")
    )
  end

  defp load_agent_schedules(socket) do
    case Link.agents({:schedules, socket.assigns.current_scope.user}) do
      {:ok, schedules} ->
        socket
        |> assign(:schedule_error?, false)
        |> stream(:agent_schedules, schedules, reset: true)

      {:error, _reason} ->
        socket |> assign(:schedule_error?, true) |> stream(:agent_schedules, [], reset: true)
    end
  end

  defp upgrade_message(%{status: :disabled}), do: "Automatic checks are off."
  defp upgrade_message(%{status: :checking}), do: "Checking for updates…"
  defp upgrade_message(%{status: :current}), do: "Jidoka is up to date."
  defp upgrade_message(%{status: :pending}), do: "A new release is in its 24-hour waiting period."

  defp upgrade_message(%{status: :available, update: %{version: version}}),
    do: "Jidoka #{version} is available."

  defp upgrade_message(%{status: :unavailable}), do: "Update information is unavailable."

  defp alias_form(params \\ %{}), do: to_form(params, as: :model_alias)

  defp link_credential_form(params), do: to_form(params, as: :link_credential)

  defp current_owner?(socket),
    do: HostAuth.live_owner?(socket.assigns) or BrowserAuth.live_owner?(socket.assigns)

  defp sign_in_providers(socket) do
    if socket.assigns.jidoka_prefix == "" and is_nil(socket.assigns[:jidoka_binding_id]),
      do: BrowserAuth.providers(),
      else: []
  end

  defp load_link_credentials(socket) do
    credentials =
      case Link.authentication({:list_link_credentials, socket.assigns.current_scope}) do
        {:ok, records} -> Enum.sort_by(records, & &1.label)
        {:error, _reason} -> []
      end

    stream(socket, :link_credentials, credentials, reset: true)
  end

  defp parse_grants(text) when is_binary(text) and byte_size(text) <= 20_000 do
    text
    |> String.split("\n", trim: true)
    |> Enum.reduce_while({:ok, %{}}, fn line, {:ok, grants} ->
      case String.split(line, ~r/\s+/, parts: 2, trim: true) do
        [operation, target] ->
          {:cont, {:ok, Map.update(grants, operation, [target], &[target | &1])}}

        [] ->
          {:cont, {:ok, grants}}

        _other ->
          {:halt, {:error, :invalid_grant}}
      end
    end)
  end

  defp parse_grants(_text), do: {:error, :invalid_grant}

  defp provider_name("github"), do: "GitHub"
  defp provider_name("google"), do: "Google"

  defp alias_error(:invalid_model_role), do: "Enter a name such as quick-chat."
  defp alias_error(:invalid_model), do: "Enter a model ID with its provider."
  defp alias_error(_reason), do: "Jidoka could not save the model alias."

  defp load_aliases(socket) do
    case Link.inference(:aliases) do
      {:ok, aliases} ->
        rows = for {name, model} <- Enum.sort(aliases), do: %{id: name, model: model}

        socket
        |> assign(:alias_list_error, false)
        |> stream(:model_aliases, rows, reset: true)

      {:error, _reason} ->
        socket
        |> assign(:alias_list_error, true)
        |> stream(:model_aliases, [], reset: true)
    end
  end

  defp load_credentials(socket) do
    socket
    |> assign(:providers, Link.inference(:providers))
    |> load_dictation()
  end

  defp load_dictation(socket) do
    model = Link.inference(:dictation_model)

    assign(socket,
      dictation_model: model,
      dictation_options: Link.inference(:dictation_options),
      dictation_form: to_form(%{"model" => (model && model.model) || ""}, as: :dictation)
    )
  end

  defp configured_providers(providers),
    do: Enum.filter(providers, &(&1.source in [:environment, :stored]))

  defp available_providers(providers), do: Enum.filter(providers, &(&1.source == :missing))

  defp start_scan(socket) do
    socket
    |> assign(:scanning, true)
    |> start_async(:scan_local_models, fn ->
      Link.inference({:scan, [mode: :local]}).local_servers
    end)
  end

  defp local_model_status(%{ready: true}), do: "Ready"
  defp local_model_status(_model), do: "Not running"

  defp local_model_status_class(%{ready: true}), do: "success"
  defp local_model_status_class(_model), do: "neutral"

  defp local_model_summary(%{ready: true, models: models}) do
    case length(models) do
      1 -> "1 model available"
      count -> "#{count} models available"
    end
  end

  defp local_model_summary(%{id: :ollama}), do: "Start Ollama to make local models available."

  defp local_model_summary(%{id: :lmstudio}),
    do: "Start the LM Studio local server to make models available."

  defp local_model_summary(%{id: :vllm}),
    do: "Start the vLLM local server to make models available."

  defp local_model_summary(_model), do: "Start the local server to make models available."

  defp status_label(:environment), do: "Environment override"
  defp status_label(:stored), do: "Configured"
  defp status_label(:missing), do: "Not configured"

  defp status_class(:environment), do: "info"
  defp status_class(:stored), do: "success"
  defp status_class(:missing), do: "neutral"
end
