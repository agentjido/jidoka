defmodule JidokaWeb.SettingsLive do
  use JidokaWeb, :live_view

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
      |> load_aliases()
      |> load_credentials()
      |> load_upgrade_status()

    socket = if connected?(socket), do: start_scan(socket), else: socket
    {:ok, socket}
  end

  attr :provider, :map, required: true

  def provider_card(assigns) do
    ~H"""
    <section id={"provider-#{@provider.id}"} class="jidoka-provider-card">
      <header>
        <div>
          <h2>{@provider.name}</h2>
          <p :if={@provider.env_var} class="font-mono">{@provider.env_var}</p>
        </div>
        <span class={["jidoka-status", status_class(@provider.source)]}>
          {status_label(@provider.source)}
        </span>
      </header>

      <form
        :if={@provider.source != :environment}
        id={"provider-#{@provider.id}-form"}
        phx-submit="save-credential"
        autocomplete="off"
      >
        <input type="hidden" name="provider" value={@provider.id} />
        <label>
          <span>{if @provider.source == :stored, do: "Replacement key", else: "API key or token"}</span>
          <input
            type="password"
            name="api_key"
            value=""
            required
            autocomplete="new-password"
            spellcheck="false"
            placeholder="Enter key"
          />
        </label>
        <div class="jidoka-settings-actions">
          <button type="submit" class="jidoka-button primary">
            {if @provider.source == :stored, do: "Replace key", else: "Save key"}
          </button>
          <button
            :if={@provider.source == :stored}
            type="button"
            phx-click="remove-credential"
            phx-value-provider={@provider.id}
            data-confirm={"Remove the saved #{@provider.name} key?"}
            class="jidoka-button danger"
          >
            Remove
          </button>
        </div>
      </form>
    </section>
    """
  end

  @impl true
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

  defp upgrade_message(%{status: :disabled}), do: "Automatic checks are off."
  defp upgrade_message(%{status: :checking}), do: "Checking for updates…"
  defp upgrade_message(%{status: :current}), do: "Jidoka is up to date."
  defp upgrade_message(%{status: :pending}), do: "A new release is in its 24-hour waiting period."

  defp upgrade_message(%{status: :available, update: %{version: version}}),
    do: "Jidoka #{version} is available."

  defp upgrade_message(%{status: :unavailable}), do: "Update information is unavailable."

  defp alias_form(params \\ %{}), do: to_form(params, as: :model_alias)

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
    assign(socket, :providers, Link.inference(:providers))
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
