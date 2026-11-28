defmodule JidokaWeb.OnboardingLive do
  @moduledoc false

  use JidokaWeb, :live_view

  alias JidokaWeb.Plugs.OnboardingGate

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns[:jidoka_user]

    case Link.onboarding({:status, user}) do
      {:ok, %{completed?: true}} ->
        {:ok, redirect(socket, to: OnboardingGate.entry_path(socket, user))}

      {:ok, status} ->
        socket =
          assign(socket,
            page_title: "Set up Jidoka",
            setup: status,
            local_device?: Link.authentication(:local_device?),
            sign_in_path: JidokaWeb.path(socket, Link.authentication(:sign_in_path)),
            register_path: JidokaWeb.path(socket, Link.authentication(:register_path)),
            operator_form: operator_form(status.default_name, ""),
            owner_form: to_form(%{"name" => "", "email" => ""}, as: :owner),
            credential_form: credential_form(),
            providers: provider_options(status.owner?, user),
            show_credential?: false,
            models: [],
            scan_state: :idle,
            finishing?: false
          )

        {:ok,
         if(connected?(socket) && status.owner? && status.can_scan?,
           do: scan(socket),
           else: socket
         )}

      {:error, _reason} ->
        {:ok, assign(socket, page_title: "Set up Jidoka", setup: nil)}
    end
  end

  @impl true
  def handle_event(
        "scan",
        _params,
        %{assigns: %{setup: %{can_scan?: true}, finishing?: false}} = socket
      ) do
    {:noreply, scan(socket)}
  end

  def handle_event("change-operator", %{"operator" => %{"name" => name} = params}, socket) do
    {:noreply, assign(socket, :operator_form, operator_form(name, Map.get(params, "model", "")))}
  end

  def handle_event("finish", %{"operator" => %{"name" => name, "model" => model}}, socket) do
    user = socket.assigns[:jidoka_user]

    case socket.assigns do
      %{finishing?: true} ->
        {:noreply, socket}

      %{setup: %{owner?: true}, scan_state: :ready, models: models} ->
        if Enum.any?(models, &(&1.id == model)) do
          {:noreply,
           socket
           |> clear_flash()
           |> assign(operator_form: operator_form(name, model), finishing?: true)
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
         |> clear_flash()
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
    name = socket.assigns.operator_form[:name].value
    selected = socket.assigns.operator_form[:model].value

    model =
      if Enum.any?(result.models, &(&1.id == selected)),
        do: selected,
        else: result.recommended_model

    {:noreply,
     assign(socket,
       models: result.models,
       operator_form: operator_form(name, model || ""),
       scan_state: :ready
     )}
  end

  def handle_async(:scan, _failure, socket) do
    {:noreply, assign(socket, models: [], scan_state: :failed)}
  end

  def handle_async(:finish, {:ok, {:ok, %{agent_id: _id}}}, socket) do
    {:noreply, push_navigate(socket, to: JidokaWeb.path(socket, ~p"/agents/operator"))}
  end

  def handle_async(:finish, {:ok, {:error, reason}}, socket) do
    {:noreply, socket |> assign(:finishing?, false) |> put_flash(:error, finish_error(reason))}
  end

  def handle_async(:finish, {:exit, _reason}, socket) do
    {:noreply,
     socket |> assign(:finishing?, false) |> put_flash(:error, finish_error(:unavailable))}
  end

  defp scan(socket) do
    user = socket.assigns[:jidoka_user]

    socket
    |> assign(:scan_state, :running)
    |> start_async(:scan, fn -> Link.onboarding({:scan, user}) end)
  end

  defp model_option(model) do
    name = String.replace_prefix(model.id, model.provider <> ":", "")
    {model.provider_name <> " · " <> name, model.id}
  end

  defp operator_form(name, model), do: to_form(%{"name" => name, "model" => model}, as: :operator)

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
