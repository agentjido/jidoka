defmodule JidokaWeb.OnboardingLive do
  @moduledoc false

  use JidokaWeb, :live_view

  alias Jidoka.UI

  alias JidokaLink.BrowserAuth
  alias JidokaWeb.Plugs.OnboardingGate

  @steps [owner: "Owner", operator: "Operator", inference: "Inference"]

  @impl true
  def mount(_params, session, socket) do
    user = socket.assigns[:jidoka_user]

    case Link.onboarding({:status, user}) do
      {:ok, %{completed?: true}} ->
        {:ok, redirect(socket, to: OnboardingGate.entry_path(socket, user))}

      {:ok, status} ->
        {:ok,
         socket
         |> assign(
           page_title: "Set up Jidoka",
           setup: status,
           steps: @steps,
           step: :owner,
           name: status.default_name,
           name_form: name_form(status.default_name),
           inference_form: inference_form("", ""),
           credential_form: credential_form(),
           providers: provider_options(status.owner?, user),
           show_credential?: false,
           models: [],
           scan_state: :idle,
           finishing?: false
         )
         |> assign_owner_entry(status, session["jidoka_local_sign_in_email"])}

      {:error, _reason} ->
        {:ok, assign(socket, page_title: "Set up Jidoka", setup: nil)}
    end
  end

  @impl true
  def handle_params(_params, _uri, %{assigns: %{setup: nil}} = socket), do: {:noreply, socket}

  def handle_params(params, _uri, socket) do
    step =
      case {socket.assigns.setup.owner?, params["step"]} do
        {false, _step} -> :owner
        {true, "inference"} -> :inference
        {true, _step} -> :operator
      end

    socket = assign(socket, :step, step)

    {:noreply,
     if(step == :inference and connected?(socket) and socket.assigns.scan_state == :idle,
       do: scan(socket),
       else: socket
     )}
  end

  @impl true
  def handle_event("change-name", %{"operator" => %{"name" => name}}, socket) do
    {:noreply, assign(socket, :name_form, name_form(name))}
  end

  def handle_event("save-name", %{"operator" => %{"name" => name}}, socket) do
    case Link.onboarding({:put_name, socket.assigns[:jidoka_user], name}) do
      {:ok, name} ->
        {:noreply,
         socket
         |> clear_flash(:error)
         |> assign(name: name, name_form: name_form(name))
         |> push_patch(to: JidokaWeb.path(socket, ~p"/?step=inference"))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, name_error(reason))}
    end
  end

  def handle_event(
        "scan",
        _params,
        %{assigns: %{setup: %{owner?: true}, finishing?: false}} = socket
      ) do
    {:noreply, scan(socket)}
  end

  def handle_event("change-inference", %{"operator" => params}, socket) do
    source = Map.get(params, "source", "")
    previous = socket.assigns.inference_form[:source].value

    model =
      if source == previous,
        do: Map.get(params, "model", ""),
        else: default_model(socket.assigns.models, source, nil)

    {:noreply, assign(socket, :inference_form, inference_form(source, model))}
  end

  def handle_event("finish", %{"operator" => %{"model" => model}}, socket) do
    user = socket.assigns[:jidoka_user]

    case socket.assigns do
      %{finishing?: true} ->
        {:noreply, socket}

      %{setup: %{owner?: true}, scan_state: :ready, models: models, name: name} ->
        if Enum.any?(models, &(&1.id == model)) do
          source = socket.assigns.inference_form[:source].value

          {:noreply,
           socket
           |> clear_flash(:error)
           |> assign(inference_form: inference_form(source, model), finishing?: true)
           |> start_async(:finish, fn -> Link.onboarding({:finish, user, name, model}) end)}
        else
          {:noreply, put_flash(socket, :error, "Select a model from the list.")}
        end

      _state ->
        {:noreply, put_flash(socket, :error, "Sign in and select a model to continue.")}
    end
  end

  def handle_event(
        "add-credential",
        _params,
        %{assigns: %{setup: %{owner?: true}, finishing?: false}} = socket
      ) do
    {:noreply, assign(socket, :show_credential?, true)}
  end

  def handle_event("cancel-credential", _params, socket) do
    {:noreply, assign(socket, show_credential?: false, credential_form: credential_form())}
  end

  def handle_event("save-credential", _params, %{assigns: %{finishing?: true}} = socket),
    do: {:noreply, socket}

  def handle_event(
        "save-credential",
        %{"credential" => %{"provider" => provider, "api_key" => key}},
        socket
      ) do
    case Link.onboarding({:put_credential, socket.assigns[:jidoka_user], provider, key}) do
      :ok ->
        {:noreply,
         socket
         |> clear_flash(:error)
         |> assign(show_credential?: false, credential_form: credential_form())
         |> scan()}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:credential_form, credential_form(provider))
         |> put_flash(:error, credential_error(reason))}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:scan, {:ok, {:ok, result}}, socket) do
    form = socket.assigns.inference_form
    selected = Enum.find(result.models, &(&1.id == form[:model].value))
    recommended = Enum.find(result.models, &(&1.id == result.recommended_model))
    chosen = selected || recommended || List.first(result.models)

    {:noreply,
     assign(socket,
       models: result.models,
       inference_form:
         inference_form((chosen && chosen.provider) || "", (chosen && chosen.id) || ""),
       scan_state: :ready
     )}
  end

  def handle_async(:scan, _failure, socket) do
    {:noreply, assign(socket, models: [], scan_state: :failed)}
  end

  def handle_async(:finish, {:ok, {:ok, %{agent_id: id}}}, socket) do
    {:noreply, push_navigate(socket, to: JidokaWeb.path(socket, ~p"/chat/dm/#{id}"))}
  end

  def handle_async(:finish, {:ok, {:error, reason}}, socket) do
    {:noreply, socket |> assign(:finishing?, false) |> put_flash(:error, finish_error(reason))}
  end

  def handle_async(:finish, {:exit, _reason}, socket) do
    {:noreply,
     socket |> assign(:finishing?, false) |> put_flash(:error, finish_error(:unavailable))}
  end

  defp assign_owner_entry(socket, %{owner?: true}, _local_email),
    do: assign(socket, :owner_entry, nil)

  defp assign_owner_entry(socket, status, local_email) do
    entry = owner_entry(socket, status)

    assign(socket,
      owner_entry: entry,
      owner_form: to_form(%{"name" => "", "email" => ""}, as: :owner),
      user_form: to_form(%{"email" => local_email || ""}, as: :user),
      local_mail?: is_binary(local_email),
      password_form:
        BrowserAuth.password_form(if(entry == :password_register, do: :register, else: :sign_in)),
      sign_in_path: JidokaWeb.path(socket, Link.authentication(:sign_in_path))
    )
  end

  defp owner_entry(socket, status) do
    local_device? = Link.authentication(:local_device?)
    standalone? = socket.assigns.jidoka_prefix == ""

    cond do
      local_device? and not status.owner_registered? ->
        :claim

      local_device? ->
        :local_device

      magic_link_available?(standalone?, status) ->
        :magic_link

      status.owner_registered? or not Link.authentication(:password_registration?) ->
        :password_sign_in

      true ->
        :password_register
    end
  end

  defp magic_link_available?(standalone?, status) do
    standalone? and BrowserAuth.magic_link_enabled?() and
      (status.owner_registered? or BrowserAuth.owner_email_configured?())
  end

  defp scan(socket) do
    user = socket.assigns[:jidoka_user]

    socket
    |> assign(:scan_state, :running)
    |> start_async(:scan, fn -> Link.onboarding({:scan, user}) end)
  end

  defp source_options(models) do
    models
    |> Enum.group_by(& &1.provider)
    |> Enum.map(fn {provider, [first | _rest] = group} ->
      count = length(group)
      noun = if(count == 1, do: "model", else: "models")

      {source_kind(Map.get(first, :source)),
       {"#{first.provider_name} · #{count} #{noun}", provider}}
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {kind, options} -> {kind, Enum.sort(options)} end)
    |> Enum.sort_by(fn {kind, _options} -> {kind != "Local server", kind} end)
  end

  defp source_kind(:local), do: "Local server"
  defp source_kind(:harness), do: "Agent CLI"
  defp source_kind(:environment), do: "Key from the environment"
  defp source_kind(_stored), do: "Saved key"

  defp model_options(models, source) do
    for model <- models, model.provider == source do
      {String.replace_prefix(model.id, model.provider <> ":", ""), model.id}
    end
  end

  defp default_model(models, source, preferred) do
    in_source = Enum.filter(models, &(&1.provider == source))

    case Enum.find(in_source, &(&1.id == preferred)) || List.first(in_source) do
      nil -> ""
      model -> model.id
    end
  end

  defp step_state(step, current) do
    order = Keyword.keys(@steps)

    cond do
      step == current ->
        "current"

      Enum.find_index(order, &(&1 == step)) < Enum.find_index(order, &(&1 == current)) ->
        "complete"

      true ->
        "incomplete"
    end
  end

  defp step_number(step), do: Enum.find_index(Keyword.keys(@steps), &(&1 == step)) + 1

  defp name_form(name), do: to_form(%{"name" => name}, as: :operator)

  defp inference_form(source, model),
    do: to_form(%{"source" => source, "model" => model}, as: :operator)

  defp credential_form(provider \\ "") do
    to_form(%{"provider" => provider, "api_key" => ""}, as: :credential)
  end

  defp provider_options(false, _user), do: []

  defp provider_options(true, user) do
    case Link.onboarding({:providers, user}) do
      {:ok, providers} -> Enum.map(providers, &{&1.name, to_string(&1.id)})
      {:error, _reason} -> []
    end
  end

  defp name_error(:invalid_agent_name), do: "Enter an Agent name of 200 bytes or less."
  defp name_error(:owner_required), do: "Sign in as the owner to continue."
  defp name_error(_reason), do: "Jidoka could not save this name. Try again."

  defp credential_error(:empty_api_key), do: "Enter an API key."
  defp credential_error(:owner_required), do: "Sign in as the owner to save a key."
  defp credential_error(_reason), do: "Jidoka could not save this provider key."

  defp finish_error(:invalid_agent_name), do: "Enter an Agent name of 200 bytes or less."

  defp finish_error(:operator_conflict),
    do: "An Agent already uses the Operator ID. Setup is still open."

  defp finish_error(:timeout),
    do: "The model took too long to reply. Try again or select a different model."

  defp finish_error(:rate_limited),
    do: "The provider limited this request. Try again or select a different model."

  defp finish_error(:invalid_model), do: "Select a model from the list."
  defp finish_error(:incompatible_model), do: "Select a model that can reply with text."
  defp finish_error(:owner_required), do: "Sign in as the owner to finish setup."

  defp finish_error(:unavailable),
    do: "The model did not reply. Check the connection or select a different model."

  defp finish_error(_reason), do: "Jidoka could not finish setup. Try again."
end
