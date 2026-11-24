defmodule JidokaWeb.AgentWorkbenchLive do
  use JidokaWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, "Agent definitions")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    with {:ok, definitions} <- Jidoka.list_agent_definitions(),
         {:ok, selected, history} <- select(params["agent"]) do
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
  def handle_event("create-blank", %{"definition" => %{"id" => id}}, socket) do
    with {:ok, preview} <- Jidoka.preview_agent_definition({:new, %{"id" => id}}),
         {:ok, saved} <- Jidoka.create_agent(preview.document) do
      {:noreply, push_patch(socket, to: ~p"/agents/#{saved.id}")}
    else
      {:error, reason} -> {:noreply, show_error(socket, reason)}
    end
  end

  def handle_event("save-document", %{"definition" => attrs}, socket) do
    with {:ok, raw} <- Jason.decode(attrs["document"] || ""),
         {:ok, preview} <- Jidoka.preview_agent_definition({:document, raw}),
         {:ok, saved} <- save(socket.assigns.selected, preview.document, attrs["base_version"]) do
      {:noreply,
       socket
       |> put_flash(:info, "Definition saved.")
       |> push_patch(to: ~p"/agents/#{saved.id}")}
    else
      {:error, reason} ->
        {:noreply, socket |> assign(:form, to_form(attrs, as: :definition)) |> show_error(reason)}
    end
  end

  def handle_event("restore", %{"version" => version, "base-version" => base}, socket) do
    with %{id: id} <- socket.assigns.selected,
         {version, ""} <- Integer.parse(version),
         {base, ""} <- Integer.parse(base),
         {:ok, restored} <- Jidoka.restore_agent(id, version, expected_stream_version: base) do
      {:noreply,
       socket
       |> put_flash(:info, "Definition restored as revision #{restored.definition_version}.")
       |> push_patch(to: ~p"/agents/#{id}")}
    else
      {:error, reason} -> {:noreply, show_error(socket, reason)}
      _ -> {:noreply, show_error(socket, :invalid_version)}
    end
  end

  defp select(nil), do: {:ok, nil, []}

  defp select(id) do
    with {:ok, definition} <- Jidoka.get_agent_definition(id),
         {:ok, history} <- Jidoka.agent_definition_history(id) do
      {:ok, definition, history}
    end
  end

  defp definition_form(nil), do: to_form(%{"id" => "", "document" => ""}, as: :definition)

  defp definition_form(definition) do
    to_form(
      %{
        "document" => Jason.encode!(definition.document, pretty: true),
        "base_version" => to_string(definition.stream_version)
      },
      as: :definition
    )
  end

  defp save(nil, document, _base), do: Jidoka.create_agent(document)

  defp save(%{id: id}, document, base) when is_binary(base) do
    case Integer.parse(base) do
      {version, ""} -> Jidoka.revise_agent(id, document, expected_stream_version: version)
      _ -> {:error, :invalid_version}
    end
  end

  defp save(_definition, _document, _base), do: {:error, :invalid_version}

  defp show_error(socket, %{issues: [%{message: message} | _]}),
    do: put_flash(socket, :error, message)

  defp show_error(socket, {:agent_stream_conflict, _}),
    do: put_flash(socket, :error, "This definition changed. Reload it before you save.")

  defp show_error(socket, _reason),
    do: put_flash(socket, :error, "The definition could not be saved.")
end
