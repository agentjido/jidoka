defmodule JidokaWeb.AgentWorkbenchLive do
  @moduledoc false

  use JidokaWeb, :live_view

  alias JidokaLink.BrowserAuth

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Agent definitions", operator_id: Link.agents(:operator_id))}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    with {:ok, definitions} <- Link.agents(:list),
         {:ok, selected, history} <- select(params["agent"], socket.assigns.current_scope) do
      {:noreply,
       socket
       |> assign(selected: selected, history: history, form: definition_form(selected))
       |> stream(:definitions, definitions, reset: true, dom_id: &"definition-#{&1.id}")}
    else
      {:error, _} ->
        {:noreply,
         socket
         |> assign(selected: nil, history: [], form: definition_form(nil))
         |> stream(:definitions, [], reset: true)
         |> put_flash(:error, "The Agent definitions could not be loaded.")}
    end
  end

  @impl true
  def handle_event(
        "open-chat",
        _params,
        %{assigns: %{selected: %{"id" => id}, current_scope: scope}} = socket
      ) do
    with {:ok, context} <- BrowserAuth.chat_context(scope, "chat.rooms.open_dm", id),
         {:ok, %{"room_id" => room_id}} <- Link.chat(context, {:open_dm, id}) do
      {:noreply, push_navigate(socket, to: JidokaWeb.path(socket, ~p"/chat/#{room_id}"))}
    else
      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "The Chat room could not be opened.")}
    end
  end

  def handle_event("create-blank", %{"definition" => %{"id" => id}}, socket) do
    with {:ok, context} <- BrowserAuth.agent_context(socket.assigns.current_scope, id),
         {:ok, %{"id" => saved_id}} <- Link.agents(context, {:create_blank, id, id}) do
      {:noreply, push_patch(socket, to: JidokaWeb.path(socket, ~p"/agents/#{saved_id}"))}
    else
      {:error, reason} -> {:noreply, show_error(socket, reason)}
    end
  end

  def handle_event("save-document", %{"definition" => attrs}, socket) do
    with {:ok, document} <- Jason.decode(attrs["document"] || ""),
         {:ok, id} <- save(socket.assigns, document, attrs["base_version"]) do
      {:noreply,
       socket
       |> put_flash(:info, "Definition saved.")
       |> push_patch(to: JidokaWeb.path(socket, ~p"/agents/#{id}"))}
    else
      {:error, reason} ->
        {:noreply, socket |> assign(:form, to_form(attrs, as: :definition)) |> show_error(reason)}
    end
  end

  def handle_event("restore", %{"version" => version, "base-version" => base}, socket) do
    with %{"id" => id} <- socket.assigns.selected,
         {version, ""} <- Integer.parse(version),
         {base, ""} <- Integer.parse(base),
         {:ok, restored} <- Link.agents({:restore, id, version, base}) do
      {:noreply,
       socket
       |> put_flash(:info, "Definition restored as revision #{restored.definition_version}.")
       |> push_patch(to: JidokaWeb.path(socket, ~p"/agents/#{id}"))}
    else
      {:error, reason} -> {:noreply, show_error(socket, reason)}
      _ -> {:noreply, show_error(socket, :invalid_version)}
    end
  end

  defp select(nil, _scope), do: {:ok, nil, []}

  defp select(id, scope) do
    with {:ok, context} <- BrowserAuth.agent_context(scope, id),
         {:ok, definition} <- Link.agents(context, {:get, id}),
         {:ok, history} <- Link.agents({:history, id}) do
      {:ok, definition, history}
    end
  end

  defp definition_form(nil), do: to_form(%{"id" => "", "document" => ""}, as: :definition)

  defp definition_form(definition) do
    to_form(
      %{
        "document" => Jason.encode!(definition["document"], pretty: true),
        "base_version" => to_string(definition["stream_version"])
      },
      as: :definition
    )
  end

  defp save(%{selected: nil}, document, _base) do
    with {:ok, saved} <- Link.agents({:create_document, document}), do: {:ok, saved.id}
  end

  defp save(%{selected: %{"id" => id}, current_scope: scope}, document, base)
       when is_binary(base) do
    with {version, ""} when version > 0 <- Integer.parse(base),
         {:ok, context} <- BrowserAuth.agent_context(scope, id),
         {:ok, _saved} <- Link.agents(context, {:revise, id, document, version}) do
      {:ok, id}
    else
      {:error, _reason} = error -> error
      _ -> {:error, :invalid_version}
    end
  end

  defp save(_definition, _document, _base), do: {:error, :invalid_version}

  defp show_error(socket, %{issues: [%{message: message} | _]}),
    do: put_flash(socket, :error, message)

  defp show_error(socket, %{"issues" => [%{"message" => message} | _]}),
    do: put_flash(socket, :error, message)

  defp show_error(socket, %{
         "code" => "agent_stream_conflict",
         "current_stream_version" => version
       }),
       do: show_error(socket, {:agent_stream_conflict, version})

  defp show_error(socket, {:agent_stream_conflict, _}),
    do: put_flash(socket, :error, "This definition changed. Reload it before you save.")

  defp show_error(socket, reason) when reason in [:reserved_agent, %{"code" => "reserved_agent"}],
    do: put_flash(socket, :error, "This Agent ID is reserved for the built-in Operator.")

  defp show_error(socket, _reason),
    do: put_flash(socket, :error, "The definition could not be saved.")
end
