defmodule JidokaWeb.AgentWorkbenchLive do
  @moduledoc false

  use JidokaWeb, :live_view

  alias Jidoka.UI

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
       |> assign(
         selected: selected,
         history: history,
         form: definition_form(selected),
         panel: panel(params),
         json_error?: false
       )
       |> load_test(selected, params["run"])
       |> load_editor(selected)
       |> stream(:definitions, definitions, reset: true, dom_id: &"definition-#{&1.id}")}
    else
      {:error, _} ->
        {:noreply,
         socket
         |> assign(
           selected: nil,
           history: [],
           form: definition_form(nil),
           panel: :definition,
           json_error?: false
         )
         |> load_test(nil, nil)
         |> load_editor(nil)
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

  def handle_event("run-agent-test", %{"test" => fields}, socket) do
    run_test(socket, fields, %{input: fields["input"]})
  end

  def handle_event(
        "rerun-agent-test",
        %{"test" => fields},
        %{assigns: %{run: %{id: run}}} = socket
      ) do
    run_test(socket, fields, %{rerun_of: run})
  end

  def handle_event("select-connection", %{"agent" => fields}, socket) do
    account = Enum.find(socket.assigns.accounts, &(&1.id == fields["inference_connection_id"]))
    fields = if account, do: Map.put(fields, "model", account.model), else: fields
    {:noreply, assign(socket, :edit_form, to_form(fields, as: :agent))}
  end

  def handle_event(
        "save-agent-revision",
        %{"agent" => fields},
        %{assigns: %{editor: %{stream_version: version}, selected: %{"id" => id}}} = socket
      ) do
    case Link.agents({:revise_fields, owner(socket), id, version, fields}) do
      {:ok, saved} ->
        message =
          if saved.stream_version == version,
            do: "No changes to save.",
            else: "Saved revision #{saved.definition_version}."

        {:noreply,
         socket
         |> put_flash(:info, message)
         |> push_patch(to: selected_path(socket, id, socket.assigns.run && socket.assigns.run.id))}

      {:error, reason} ->
        {:noreply, show_editor_error(socket, fields, reason)}
    end
  end

  def handle_event("save-document", %{"definition" => attrs}, socket) do
    with {:ok, document} <- Jason.decode(attrs["document"] || ""),
         {:ok, id} <- save(socket.assigns, document, attrs["base_version"]) do
      {:noreply,
       socket
       |> put_flash(:info, "Definition saved.")
       |> push_patch(to: selected_path(socket, id, socket.assigns.run && socket.assigns.run.id))}
    else
      {:error, reason} ->
        {:noreply,
         socket
         |> assign(form: to_form(attrs, as: :definition), json_error?: true)
         |> show_error(reason)}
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

  @impl true
  def handle_info(
        {:poll_agent_test, agent, id},
        %{assigns: %{selected: %{"id" => agent}, run: %{id: id, status: :running}}} = socket
      ) do
    {:noreply, load_run(socket, agent, id)}
  end

  def handle_info({:poll_agent_test, _agent, _id}, socket), do: {:noreply, socket}

  defp load_test(socket, %{"id" => agent}, run) do
    profile =
      case Link.agents({:test_profile, owner(socket), agent}) do
        {:ok, profile} -> profile
        {:error, _reason} -> nil
      end

    socket
    |> assign(profile: profile, test_form: test_form(profile))
    |> load_run(agent, run)
  end

  defp load_test(socket, nil, _run),
    do: assign(socket, profile: nil, run: nil, test_form: nil, retry_form: nil)

  defp load_editor(socket, selected) do
    case selected && Link.agents({:editor, owner(socket), selected["id"]}) do
      {:ok, editor} ->
        assign(socket,
          editor: editor,
          accounts: editor_accounts(socket, editor.fields),
          edit_form: to_form(editor.fields, as: :agent),
          conflict: nil
        )

      _unavailable ->
        assign(socket, editor: nil, edit_form: nil, conflict: nil)
    end
  end

  defp load_run(socket, _agent, nil), do: assign(socket, run: nil, retry_form: nil)

  defp load_run(socket, agent, id) do
    case Link.agents({:get_test, owner(socket), agent, id}) do
      {:ok, %{status: :running} = run} ->
        if connected?(socket), do: Process.send_after(self(), {:poll_agent_test, agent, id}, 300)
        assign(socket, run: run, retry_form: nil)

      {:ok, run} ->
        assign(socket, run: run, retry_form: retry_form(run, socket.assigns.profile))

      {:error, reason} ->
        socket |> assign(run: nil, retry_form: nil) |> show_test_error(reason)
    end
  end

  defp run_test(socket, %{"version" => version, "id" => id} = fields, input)
       when is_binary(version) do
    with %{"id" => agent} <- socket.assigns.selected,
         {version, ""} <- Integer.parse(version),
         request = Map.merge(input, %{id: id, revision: version}),
         {:ok, run} <- Link.agents({:start_test, owner(socket), agent, request}) do
      {:noreply, push_patch(socket, to: selected_path(socket, agent, run.id))}
    else
      {:error, reason} ->
        socket =
          if Map.has_key?(input, :input),
            do: assign(socket, :test_form, to_form(fields, as: :test)),
            else: socket

        {:noreply, show_test_error(socket, reason)}

      _invalid ->
        {:noreply, show_test_error(socket, :invalid_test_request)}
    end
  end

  defp run_test(socket, _fields, _input),
    do: {:noreply, show_test_error(socket, :invalid_test_request)}

  defp test_form(nil), do: nil

  defp test_form(profile),
    do:
      to_form(%{"id" => Jido.Id.uuid7(), "version" => to_string(profile.revision), "input" => ""},
        as: :test
      )

  defp retry_form(%{status: :failed, revision: before}, %{revision: current} = profile)
       when current > before,
       do: test_form(profile)

  defp retry_form(%{status: :unknown, revision: before}, %{revision: current} = profile)
       when current >= before,
       do: test_form(profile)

  defp retry_form(_run, _profile), do: nil

  defp editor_accounts(socket, %{"model" => _}) do
    case Link.inference({:connections, owner(socket)}) do
      {:ok, accounts} -> accounts
      _ -> []
    end
  end

  defp editor_accounts(_, _), do: []

  defp account_options(accounts, selected) do
    options =
      for a <- accounts do
        {"#{a.name} · #{a.model} · #{String.slice(a.id, -8..-1)}", a.id}
      end

    # Keep a revoked selection visible until the owner explicitly replaces it.
    options =
      if selected not in [nil, ""] and not List.keymember?(options, selected, 1),
        do: [{"Unavailable account", selected} | options],
        else: options

    [{"Default model credentials", ""} | options]
  end

  defp owner(socket), do: socket.assigns.current_scope.user

  defp selected_path(target, agent, nil), do: JidokaWeb.path(target, ~p"/agents/#{agent}")

  defp selected_path(target, agent, run),
    do: JidokaWeb.path(target, ~p"/agents/#{agent}?#{%{run: run}}")

  defp panel(%{"view" => "definition"}), do: :definition
  defp panel(%{"view" => "history"}), do: :history
  defp panel(%{"view" => "tests"}), do: :tests
  defp panel(%{"run" => _}), do: :tests
  defp panel(_params), do: :definition

  defp panel_path(target, agent, nil, :definition), do: selected_path(target, agent, nil)

  defp panel_path(target, agent, run, panel) do
    query = %{view: Atom.to_string(panel)}
    query = if run, do: Map.put(query, :run, run.id), else: query
    JidokaWeb.path(target, ~p"/agents/#{agent}?#{query}")
  end

  defp show_editor_error(socket, fields, {:agent_stream_conflict, version}) do
    assign(socket, edit_form: to_form(fields, as: :agent), conflict: version)
  end

  defp show_editor_error(socket, fields, %{issues: issues} = reason) do
    form_fields = %{
      "name" => :name,
      "description" => :description,
      "model" => :model,
      "prompt" => :prompt
    }

    errors =
      for %{path: [field], message: message} <- issues,
          {:ok, key} <- [Map.fetch(form_fields, field)],
          do: {key, {message, []}}

    socket = assign(socket, :edit_form, to_form(fields, as: :agent, errors: errors))
    if errors == [], do: show_error(socket, reason), else: socket
  end

  defp show_editor_error(socket, fields, reason),
    do: socket |> assign(:edit_form, to_form(fields, as: :agent)) |> show_error(reason)

  defp show_test_error(socket, {:agent_stream_conflict, _} = reason),
    do: show_error(socket, reason)

  defp show_test_error(socket, %{issues: [_ | _]} = reason), do: show_error(socket, reason)

  defp show_test_error(socket, reason) do
    message =
      case reason do
        :invalid_test_input -> "Enter text of up to 16,000 bytes."
        :test_run_not_found -> "This test run is unavailable."
        :test_revision_required -> "Save a newer revision before you run this input again."
        :test_run_not_retryable -> "Only a failed or unknown outcome can be retried."
        :test_request_conflict -> "This request changed. Reload the page and try again."
        :unsupported_test_agent -> "Use a basic chat Agent with a valid model and instructions."
        _other -> "The Agent test is unavailable."
      end

    put_flash(socket, :error, message)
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

  defp show_error(socket, reason)
       when reason in [:code_owned_agent, %{"code" => "code_owned_agent"}],
       do: put_flash(socket, :error, "Change this Agent definition in the host application code.")

  defp show_error(socket, :inference_connection_unavailable),
    do:
      put_flash(
        socket,
        :error,
        "The account is unavailable. Select another account or use the default credentials."
      )

  defp show_error(socket, :inference_connection_denied),
    do: put_flash(socket, :error, "Check the account model and the host settings for this Agent.")

  defp show_error(socket, _reason),
    do: put_flash(socket, :error, "The definition could not be saved.")

  defp run_state(:running), do: "running"
  defp run_state(:succeeded), do: "complete"
  defp run_state(:failed), do: "failed"
  defp run_state(_status), do: "unknown"

  defp run_label(:running), do: "Test in progress"
  defp run_label(:succeeded), do: "Test passed"
  defp run_label(:failed), do: "Test failed"
  defp run_label(_status), do: "Outcome unknown"
end
