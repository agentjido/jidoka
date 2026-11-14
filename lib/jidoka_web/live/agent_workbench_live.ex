defmodule JidokaWeb.AgentWorkbenchLive do
  use JidokaWeb, :live_view

  import JidokaWeb.AgentWorkbenchLive.Components

  @panels ~w(stored derived runtime)
  @stream_signal_types ~w(
    jido.ai.model.stream.started
    jido.ai.model.stream.chunk
    jido.ai.model.stream.completed
    jido.ai.model.stream.failed
  )

  @workspace_customers [
    %{
      name: "Acme Corp",
      company: "Acme Corporation",
      status: "Active",
      tone: "success",
      owner: "Jane Doe",
      initials: "JD",
      updated: "Apr 23, 2025"
    },
    %{
      name: "Globex",
      company: "Globex Industries",
      status: "Prospect",
      tone: "info",
      owner: "Mark Kim",
      initials: "MK",
      updated: "Apr 22, 2025"
    },
    %{
      name: "Soylent",
      company: "Soylent Corp",
      status: "Active",
      tone: "success",
      owner: "Alex Lee",
      initials: "AL",
      updated: "Apr 21, 2025"
    },
    %{
      name: "Initech",
      company: "Initech LLC",
      status: "At risk",
      tone: "warning",
      owner: "Priya Rao",
      initials: "PR",
      updated: "Apr 20, 2025"
    },
    %{
      name: "Umbrella",
      company: "Umbrella Corporation",
      status: "Inactive",
      tone: "neutral",
      owner: "Jordan Tan",
      initials: "JT",
      updated: "Apr 18, 2025"
    },
    %{
      name: "Hooli",
      company: "Hooli Ltd",
      status: "Active",
      tone: "success",
      owner: "Sam Chen",
      initials: "SC",
      updated: "Apr 17, 2025"
    }
  ]

  @impl true
  def mount(_params, _session, socket) do
    bot_options = Jidoka.bot_builder_options()

    socket =
      socket
      |> assign(:page_title, "Agents")
      |> assign(:actions, Jidoka.actions())
      |> assign(:bot_options, bot_options)
      |> assign(:bot_form, bot_form(default_bot_values(bot_options)))
      |> assign(:bot_errors, %{})
      |> assign(:document_form, document_form())
      |> assign(:operation_form, operation_form(nil, nil))
      |> assign(:revision_form, revision_form(nil))
      |> assign(:activation_form, activation_form(nil))
      |> assign(:restore_form, restore_form(nil))
      |> assign(:panel, "stored")
      |> assign(:selected_id, "new")
      |> assign(:selected_agent, nil)
      |> assign(:selected_operation, nil)
      |> assign(:definition_history, [])
      |> assign(:event_history, [])
      |> assign(:comparison, nil)
      |> assign(:responses, %{})
      |> assign(:sessions_by_agent, %{})
      |> assign(:selected_session_id, nil)
      |> assign(:interaction_form, interaction_form())
      |> assign(:streaming_request, nil)
      |> assign(:settings_open, false)
      |> assign(:workspace_open, true)
      |> assign(:workspace_maximized, false)
      |> assign(:workspace_tab, "preview")
      |> assign(:workspace_view, "table")
      |> load_agents()

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    requested_id =
      cond do
        socket.assigns.live_action == :new -> "new"
        is_binary(params["agent"]) -> params["agent"]
        lead = lead_agent(socket.assigns.agents) -> lead.id
        true -> nil
      end

    {:noreply, select_agent(socket, requested_id, params["panel"])}
  end

  @impl true
  def handle_event("create-agent", %{"document" => %{"json" => json}}, socket) do
    result =
      with {:ok, document} <- decode_json_object(json, "Agent document"),
           do: Jidoka.create_and_enable_agent(document)

    case result do
      {:ok, agent} ->
        created(socket, agent)

      {:error, {:agent_enabled_but_not_materialized, id, reason}} ->
        partially_created(socket, id, json, reason)

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:document_form, document_form(json))
         |> put_flash(:error, error_message(reason))}
    end
  end

  def handle_event("create-bot", %{"bot" => params}, socket) do
    case Jidoka.create_bot(params) do
      {:ok, agent} ->
        bot_created(socket, agent)

      {:error, %{code: :bot_enabled_not_materialized, agent_id: id, fields: fields}} ->
        bot_partially_created(socket, id, params, fields)

      {:error, %{fields: fields}} ->
        {:noreply,
         socket
         |> assign(:bot_form, bot_form(params))
         |> assign(:bot_errors, fields)
         |> put_flash(:error, "Correct the marked bot fields.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "The bot could not be saved.")}
    end
  end

  def handle_event("enable-agent", _params, socket) do
    agent_command(socket, "Agent enabled.", fn agent ->
      Jidoka.enable_agent(agent.id, expected_stream_version: agent.stored.stream_version)
    end)
  end

  def handle_event("disable-agent", _params, socket) do
    agent_command(socket, "Agent disabled.", fn agent ->
      Jidoka.disable_agent(agent.id, expected_stream_version: agent.stored.stream_version)
    end)
  end

  def handle_event("set-activation", %{"intent" => %{"activation" => value}}, socket) do
    with {:ok, activation} <- activation(value) do
      agent_command(socket, "Activation intent updated.", fn agent ->
        Jidoka.set_agent_activation(agent.id, activation,
          expected_stream_version: agent.stored.stream_version
        )
      end)
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  def handle_event(
        "revise-agent",
        %{"revision" => %{"json" => json, "state_policy" => policy}},
        socket
      ) do
    with {:ok, document} <- decode_json_object(json, "Agent definition"),
         {:ok, state_policy} <- state_policy(policy) do
      agent_command(socket, "Agent definition revised.", fn agent ->
        Jidoka.revise_agent(agent.id, document,
          expected_stream_version: agent.stored.stream_version,
          state_policy: state_policy
        )
      end)
    else
      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:revision_form, revision_form(json, policy))
         |> put_flash(:error, error_message(reason))}
    end
  end

  def handle_event("compare-definition", %{"version" => version}, socket) do
    with {version, ""} <- Integer.parse(version),
         entry when not is_nil(entry) <-
           Enum.find(socket.assigns.definition_history, &(&1.definition_version == version)),
         %{stored: %{document: current, definition_version: current_version}} <-
           socket.assigns.selected_agent do
      comparison = %{
        selected_version: version,
        current_version: current_version,
        selected_document: entry.document,
        current_document: current,
        changed_fields: changed_fields(entry.document, current)
      }

      {:noreply,
       socket
       |> assign(:comparison, comparison)
       |> assign(:restore_form, restore_form(version))}
    else
      _other -> {:noreply, put_flash(socket, :error, "Select a valid definition version.")}
    end
  end

  def handle_event(
        "restore-definition",
        %{"restore" => %{"definition_version" => version, "state_policy" => policy}},
        socket
      ) do
    with {version, ""} <- Integer.parse(version),
         {:ok, state_policy} <- state_policy(policy) do
      agent_command(socket, "Historical definition restored as a new head.", fn agent ->
        Jidoka.restore_agent(agent.id, version,
          expected_stream_version: agent.stored.stream_version,
          state_policy: state_policy
        )
      end)
    else
      _other -> {:noreply, put_flash(socket, :error, "Select a valid restore request.")}
    end
  end

  def handle_event("select-operation", %{"operation" => %{"signal_type" => signal_type}}, socket) do
    operation = find_operation(socket.assigns.selected_agent, signal_type)

    {:noreply,
     socket
     |> assign(:selected_operation, operation)
     |> assign(:operation_form, operation_form(socket.assigns.selected_id, operation))
     |> assign(:interaction_form, interaction_form(operation))}
  end

  def handle_event("toggle-settings", _params, socket) do
    {:noreply, update(socket, :settings_open, &(!&1))}
  end

  def handle_event("close-settings", _params, socket) do
    {:noreply, assign(socket, :settings_open, false)}
  end

  def handle_event("set-workspace-tab", %{"tab" => tab}, socket)
      when tab in ["preview", "data", "versions"] do
    {:noreply, assign(socket, :workspace_tab, tab)}
  end

  def handle_event("toggle-workspace", _params, socket) do
    {:noreply,
     socket
     |> update(:workspace_open, &(!&1))
     |> assign(:workspace_maximized, false)}
  end

  def handle_event("toggle-workspace-maximized", _params, socket) do
    {:noreply, update(socket, :workspace_maximized, &(!&1))}
  end

  def handle_event("edit-workspace-customer", _params, socket) do
    {:noreply,
     socket
     |> assign(:workspace_tab, "preview")
     |> assign(:workspace_view, "edit")}
  end

  def handle_event("close-workspace-editor", _params, socket) do
    {:noreply, assign(socket, :workspace_view, "table")}
  end

  def handle_event("save-workspace-customer", _params, socket) do
    {:noreply,
     socket
     |> assign(:workspace_view, "table")
     |> put_flash(:info, "Example customer saved in the workspace preview.")}
  end

  def handle_event("select-session", %{"id" => session_id}, socket) do
    agent = socket.assigns.selected_agent

    if agent &&
         Enum.any?(sessions_for(agent, socket.assigns.sessions_by_agent), &(&1.id == session_id)) do
      case Jidoka.get_session(session_id) do
        {:ok, %{agent_id: agent_id} = session} when agent_id == agent.id ->
          {:noreply,
           socket
           |> put_selected_session(agent.id, session)
           |> assign(:interaction_form, interaction_form())}

        {:error, reason} ->
          {:noreply, put_flash(socket, :error, error_message(reason))}

        _other ->
          {:noreply, put_flash(socket, :error, "Select a valid session.")}
      end
    else
      {:noreply, put_flash(socket, :error, "Select a valid session.")}
    end
  end

  def handle_event("new-session", _params, socket) do
    case socket.assigns.selected_agent do
      agent when not is_nil(agent) ->
        if ai_agent?(agent) do
          number = session_count(socket, agent.id) + 1

          case Jidoka.create_session(agent.id, title: "Conversation #{number}") do
            {:ok, session} ->
              session = present_session(session)

              {:noreply,
               socket
               |> update(
                 :sessions_by_agent,
                 fn sessions_by_agent ->
                   Map.update(sessions_by_agent, agent.id, [session], fn sessions ->
                     [session | Enum.map(sessions, &clear_session_messages/1)]
                   end)
                 end
               )
               |> assign(:selected_session_id, session.id)
               |> assign(:interaction_form, interaction_form())}

            {:error, reason} ->
              {:noreply, put_flash(socket, :error, error_message(reason))}
          end
        else
          {:noreply, put_flash(socket, :error, "This Agent does not use conversation sessions.")}
        end

      nil ->
        {:noreply, put_flash(socket, :error, "Select an Agent before you create a session.")}
    end
  end

  def handle_event("send-message", %{"interaction" => %{"input" => input}}, socket) do
    input = String.trim(input)
    agent = socket.assigns.selected_agent
    operation = socket.assigns.selected_operation

    cond do
      is_nil(agent) or is_nil(operation) ->
        {:noreply, put_flash(socket, :error, "Select an Agent before you send a message.")}

      not ai_operation?(operation) ->
        {:noreply, put_flash(socket, :error, "This Agent does not provide a conversation route.")}

      input == "" ->
        {:noreply,
         socket
         |> assign(:interaction_form, interaction_form(input))
         |> put_flash(:error, "Write a message before you send it.")}

      is_map(socket.assigns.streaming_request) ->
        {:noreply, put_flash(socket, :error, "Wait for the current response to finish.")}

      true ->
        session_id = socket.assigns.selected_session_id
        request_token = System.unique_integer([:positive, :monotonic])
        request_key = {:ai_request, request_token}
        stream_topic = "jidoka:ai-stream:#{request_token}"
        :ok = Phoenix.PubSub.subscribe(Jidoka.PubSub, stream_topic)

        {socket, message_id} =
          socket
          |> append_session_message(agent.id, session_id, :user, input)
          |> start_streaming_message(agent.id, session_id)

        request = %{
          key: request_key,
          agent_id: agent.id,
          session_id: session_id,
          message_id: message_id,
          stream_topic: stream_topic
        }

        {:noreply,
         socket
         |> assign(:streaming_request, request)
         |> assign(:interaction_form, interaction_form())
         |> start_async(request_key, fn ->
           Jidoka.send_message(
             session_id,
             input,
             stream: true,
             timeout: 180_000,
             context: %{
               jido_ai_dispatch: {:pubsub, target: Jidoka.PubSub, topic: stream_topic}
             }
           )
         end)}
    end
  end

  def handle_event("run-interaction", %{"interaction" => params}, socket) do
    agent = socket.assigns.selected_agent
    operation = socket.assigns.selected_operation

    with %{} <- agent,
         %{} <- operation,
         false <- ai_operation?(operation),
         {:ok, input} <- interaction_input(operation, params),
         {:ok, response} <- Jidoka.call(agent.id, operation["signal_type"], input) do
      response = result_text(response)

      {:noreply,
       socket
       |> assign(:responses, Map.put(socket.assigns.responses, agent.id, response))
       |> assign(:interaction_form, interaction_form(operation))
       |> load_agents()
       |> refresh_selected_agent()}
    else
      {:error, reason} -> {:noreply, invoke_failed_state(socket, reason)}
      _other -> {:noreply, invoke_failed_state(socket, :unknown_operation)}
    end
  end

  def handle_event(
        "invoke",
        %{
          "operation" => %{
            "agent_id" => agent_id,
            "signal_type" => signal_type,
            "input" => input
          }
        },
        socket
      ) do
    result =
      with {:ok, input} <- decode_json_object(input, "Operation input"),
           %{} <- find_operation(socket.assigns.selected_agent, signal_type),
           true <- agent_id == socket.assigns.selected_id,
           do: Jidoka.call(agent_id, signal_type, input)

    case result do
      {:ok, response} ->
        socket =
          socket
          |> assign(
            :responses,
            Map.put(socket.assigns.responses, agent_id, result_text(response))
          )
          |> load_agents()
          |> refresh_selected_agent()

        {:noreply, socket}

      {:error, reason} ->
        invoke_failed(socket, reason)

      _other ->
        invoke_failed(socket, :unknown_operation)
    end
  end

  def handle_event(
        "hibernate-agent",
        _params,
        %{assigns: %{selected_agent: %{id: id}}} = socket
      ) do
    lifecycle_action(socket, id, :hibernate)
  end

  def handle_event("thaw-agent", _params, %{assigns: %{selected_agent: %{id: id}}} = socket) do
    lifecycle_action(socket, id, :thaw)
  end

  def handle_event(event, _params, socket)
      when event in ["enable-agent", "disable-agent", "hibernate-agent", "thaw-agent"] do
    {:noreply, put_flash(socket, :error, "Select an Agent before you run this command.")}
  end

  @impl true
  def handle_info(
        %Jido.Signal{type: "jido.ai.model.stream.started", data: data},
        %{assigns: %{streaming_request: request}} = socket
      )
      when is_map(request) do
    case stream_id(data) do
      stream_id when is_binary(stream_id) ->
        request = Map.put(request, :stream_id, stream_id)

        {:noreply,
         socket
         |> reset_streamed_text(request)
         |> assign(:streaming_request, request)}

      _stream_id ->
        {:noreply, socket}
    end
  end

  def handle_info(
        %Jido.Signal{type: "jido.ai.model.stream.chunk", data: data},
        %{assigns: %{streaming_request: request}} = socket
      )
      when is_map(request) do
    current_stream_id = Map.get(request, :stream_id)

    case {stream_id(data), streamed_text(data), streamed_tool(data)} do
      {stream_id, text, _tool}
      when stream_id == current_stream_id and is_binary(text) and text != "" ->
        {:noreply, append_streamed_text(socket, request, text)}

      {stream_id, _text, tool}
      when stream_id == current_stream_id and is_map(tool) ->
        {:noreply, record_streamed_tool(socket, request, tool)}

      _chunk ->
        {:noreply, socket}
    end
  end

  def handle_info(%Jido.Signal{type: type}, socket) when type in @stream_signal_types,
    do: {:noreply, socket}

  def handle_info(%Jido.Signal{}, socket), do: {:noreply, socket}

  @impl true
  def handle_async(
        key,
        {:ok, result},
        %{assigns: %{streaming_request: %{key: key} = request}} = socket
      ) do
    case result do
      {:ok, response} ->
        socket = merge_completed_tools(socket, request, response)

        response =
          response
          |> result_text()
          |> final_stream_content(socket, request)

        {:noreply,
         socket
         |> finish_streaming_message(request, response)
         |> unsubscribe_stream(request)
         |> assign(:streaming_request, nil)
         |> assign(:responses, Map.put(socket.assigns.responses, request.agent_id, response))
         |> load_agent_sessions(request.agent_id, request.session_id)
         |> load_agents()
         |> refresh_selected_agent()}

      {:error, reason} ->
        {:noreply, fail_streaming_request(socket, request, reason)}

      _other ->
        {:noreply, fail_streaming_request(socket, request, :unknown_operation)}
    end
  end

  def handle_async(
        key,
        {:exit, reason},
        %{assigns: %{streaming_request: %{key: key} = request}} = socket
      ) do
    {:noreply, fail_streaming_request(socket, request, reason)}
  end

  def handle_async(_key, _result, socket), do: {:noreply, socket}

  defp created(socket, agent) do
    socket =
      socket
      |> put_flash(:info, "#{agent.name} was validated, created, and enabled.")
      |> assign(:document_form, document_form())
      |> load_agents()
      |> push_patch(to: agent_path(agent.id, "stored"))

    {:noreply, socket}
  end

  defp bot_created(socket, agent) do
    state = if agent.stored.enabled, do: "enabled", else: "disabled"

    socket =
      socket
      |> put_flash(:info, "#{agent.name} was saved with #{state} intent.")
      |> assign(:bot_form, bot_form(default_bot_values(socket.assigns.bot_options)))
      |> assign(:bot_errors, %{})
      |> load_agents()
      |> push_patch(to: agent_path(agent.id, "stored"))

    {:noreply, socket}
  end

  defp bot_partially_created(socket, id, params, fields) do
    socket =
      socket
      |> assign(:bot_form, bot_form(params))
      |> assign(:bot_errors, fields)
      |> load_agents()
      |> select_agent(id, "stored")
      |> put_flash(:error, "The bot was saved, but Runtime is not ready.")
      |> push_patch(to: agent_path(id, "stored"))

    {:noreply, socket}
  end

  defp partially_created(socket, id, json, reason) do
    socket =
      socket
      |> assign(:document_form, document_form(json))
      |> load_agents()
      |> select_agent(id, "stored")
      |> put_flash(:error, partial_success_message(id, reason))
      |> push_patch(to: agent_path(id, "stored"))

    {:noreply, socket}
  end

  defp agent_command(%{assigns: %{selected_agent: nil}} = socket, _message, _command) do
    {:noreply, put_flash(socket, :error, "Select an Agent before you run this command.")}
  end

  defp agent_command(socket, message, command) do
    agent = socket.assigns.selected_agent

    case command.(agent) do
      {:ok, _agent} ->
        {:noreply,
         socket
         |> reload_selected_agent(agent.id)
         |> put_flash(:info, message)}

      {:error, reason} ->
        {:noreply,
         socket
         |> reload_selected_agent(agent.id)
         |> put_flash(:error, error_message(reason))}

      :ok ->
        {:noreply,
         socket
         |> reload_selected_agent(agent.id)
         |> put_flash(:info, message)}
    end
  end

  defp invoke_failed(socket, reason), do: {:noreply, invoke_failed_state(socket, reason)}

  defp invoke_failed_state(socket, reason) do
    socket
    |> load_agents()
    |> refresh_selected_agent()
    |> put_flash(:error, error_message(reason))
  end

  defp lifecycle_action(socket, id, action) do
    result =
      case action do
        :hibernate -> Jidoka.hibernate_agent(id)
        :thaw -> Jidoka.thaw_agent(id)
      end

    socket = reload_selected_agent(socket, id)

    case result do
      {:ok, _agent} ->
        {:noreply, put_flash(socket, :info, lifecycle_success_message(id, action))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, lifecycle_error_message(action, reason))}
    end
  end

  defp load_agents(socket) do
    case Jidoka.list_agents() do
      {:ok, agents} ->
        assign(socket, :agents, agents)

      {:error, reason} ->
        socket
        |> assign(:agents, [])
        |> put_flash(:error, error_message(reason))
    end
  end

  defp select_agent(socket, requested_id, requested_panel) do
    panel = if requested_panel in @panels, do: requested_panel, else: "stored"

    case agent_for(socket.assigns.agents, requested_id) do
      nil ->
        socket
        |> assign(:page_title, "New agent")
        |> assign(:selected_id, "new")
        |> assign(:selected_agent, nil)
        |> assign(:selected_operation, nil)
        |> assign(:operation_form, operation_form(nil, nil))
        |> assign(:interaction_form, interaction_form())
        |> assign(:selected_session_id, nil)
        |> assign(:settings_open, false)
        |> assign(:workspace_maximized, false)
        |> assign(:workspace_view, "table")
        |> assign(:revision_form, revision_form(nil))
        |> assign(:activation_form, activation_form(nil))
        |> assign(:restore_form, restore_form(nil))
        |> assign(:definition_history, [])
        |> assign(:event_history, [])
        |> assign(:comparison, nil)
        |> assign(:panel, panel)
        |> stream(:definition_history, [], reset: true, dom_id: &definition_history_dom_id/1)
        |> stream(:event_history, [], reset: true, dom_id: &event_history_dom_id/1)

      agent ->
        operation = interaction_operation(agent)

        socket
        |> assign(:page_title, agent.name)
        |> assign(:selected_id, agent.id)
        |> assign(:selected_agent, agent)
        |> assign(:selected_operation, operation)
        |> assign(:operation_form, operation_form(agent.id, operation))
        |> assign(:interaction_form, interaction_form(operation))
        |> assign(:settings_open, false)
        |> assign(:workspace_maximized, false)
        |> assign(:workspace_view, "table")
        |> assign(:revision_form, revision_form(agent))
        |> assign(:activation_form, activation_form(agent))
        |> assign(:restore_form, restore_form(nil))
        |> assign(:comparison, nil)
        |> assign(:panel, panel)
        |> load_history(agent.id)
        |> ensure_agent_session(agent)
    end
  end

  defp load_history(socket, id) do
    definition_history = history_value(Jidoka.agent_definition_history(id))
    event_history = history_value(Jidoka.agent_event_history(id))

    socket
    |> assign(:definition_history, definition_history)
    |> assign(:event_history, event_history)
    |> stream(:definition_history, definition_history,
      reset: true,
      dom_id: &definition_history_dom_id/1
    )
    |> stream(:event_history, event_history, reset: true, dom_id: &event_history_dom_id/1)
  end

  defp history_value({:ok, history}), do: history
  defp history_value({:error, _reason}), do: []

  defp reload_selected_agent(socket, id) do
    socket
    |> load_agents()
    |> select_agent(id, socket.assigns.panel)
  end

  defp refresh_selected_agent(%{assigns: %{selected_id: "new"}} = socket), do: socket

  defp refresh_selected_agent(socket) do
    case agent_for(socket.assigns.agents, socket.assigns.selected_id) do
      nil -> select_agent(socket, nil, socket.assigns.panel)
      agent -> assign(socket, :selected_agent, agent)
    end
  end

  defp agent_for(agents, id) when is_binary(id), do: Enum.find(agents, &(&1.id == id))
  defp agent_for(_agents, _id), do: nil

  defp find_operation(nil, _signal_type), do: nil

  defp find_operation(agent, signal_type) do
    Enum.find(agent.derived.operations, &(&1["signal_type"] == signal_type))
  end

  defp interaction_operation(agent) do
    Enum.find(agent.derived.operations, &ai_operation?/1) || List.first(agent.derived.operations)
  end

  defp ai_agent?(nil), do: false
  defp ai_agent?(agent), do: Enum.any?(agent.derived.operations, &ai_operation?/1)

  defp lead_agent(agents), do: Enum.find(agents, &(&1.id == "jido")) || List.first(agents)

  defp supporting_agents(agents) do
    case lead_agent(agents) do
      nil -> []
      lead -> Enum.reject(agents, &(&1.id == lead.id))
    end
  end

  defp workspace_customers, do: @workspace_customers

  defp ai_operation?(%{"signal_type" => "jido.ai.request"}), do: true

  defp ai_operation?(operation) when is_map(operation) do
    operation
    |> target_id()
    |> String.starts_with?("jido.ai/")
  end

  defp ai_operation?(_operation), do: false

  defp ensure_agent_session(socket, agent) do
    if ai_agent?(agent) do
      case Jidoka.list_session_summaries(agent.id) do
        {:ok, []} ->
          case Jidoka.create_session(agent.id) do
            {:ok, session} -> put_agent_sessions(socket, agent.id, [session], session.id)
            {:error, reason} -> put_flash(socket, :error, error_message(reason))
          end

        {:ok, sessions} ->
          selected_id =
            if Enum.any?(sessions, &(&1.id == socket.assigns.selected_session_id)),
              do: socket.assigns.selected_session_id,
              else: List.first(sessions).id

          put_agent_session_summaries(socket, agent.id, sessions, selected_id)

        {:error, reason} ->
          put_flash(socket, :error, error_message(reason))
      end
    else
      assign(socket, :selected_session_id, nil)
    end
  end

  defp sessions_for(nil, _sessions_by_agent), do: []

  defp sessions_for(agent, sessions_by_agent),
    do: Map.get(sessions_by_agent, agent.id, [])

  defp selected_session(agent, sessions_by_agent, session_id) do
    Enum.find(sessions_for(agent, sessions_by_agent), &(&1.id == session_id))
  end

  defp session_count(socket, agent_id),
    do: socket.assigns.sessions_by_agent |> Map.get(agent_id, []) |> length()

  defp load_agent_sessions(socket, agent_id, selected_id) do
    case Jidoka.list_session_summaries(agent_id) do
      {:ok, sessions} -> put_agent_session_summaries(socket, agent_id, sessions, selected_id)
      {:error, reason} -> put_flash(socket, :error, error_message(reason))
    end
  end

  defp put_agent_session_summaries(socket, agent_id, sessions, selected_id) do
    case Jidoka.get_session(selected_id) do
      {:ok, selected} ->
        sessions =
          Enum.map(sessions, fn
            %{id: ^selected_id} -> selected
            summary -> summary
          end)

        put_agent_sessions(socket, agent_id, sessions, selected_id)

      {:error, reason} ->
        put_flash(socket, :error, error_message(reason))
    end
  end

  defp put_agent_sessions(socket, agent_id, sessions, selected_id) do
    sessions = Enum.map(sessions, &present_session/1)

    socket
    |> update(:sessions_by_agent, &Map.put(&1, agent_id, sessions))
    |> assign(:selected_session_id, selected_id)
  end

  defp present_session(session) do
    %{
      id: session.id,
      title: session.title,
      activity: activity(session),
      messages: present_messages(Map.get(session, :messages, []))
    }
  end

  defp put_selected_session(socket, agent_id, session) do
    selected = present_session(session)

    socket
    |> update(:sessions_by_agent, fn sessions_by_agent ->
      Map.update(sessions_by_agent, agent_id, [selected], fn sessions ->
        Enum.map(sessions, fn
          %{id: id} when id == selected.id -> selected
          summary -> clear_session_messages(summary)
        end)
      end)
    end)
    |> assign(:selected_session_id, selected.id)
  end

  defp clear_session_messages(session), do: %{session | messages: []}

  defp activity(%{last_message_at_ms: 0}), do: "New"
  defp activity(_session), do: "Now"

  defp present_messages(messages) do
    messages
    |> Enum.chunk_by(fn message -> message.run_id || {:message, message.id} end)
    |> Enum.flat_map(&present_message_group/1)
  end

  defp present_message_group(messages) do
    users =
      messages
      |> Enum.filter(&(&1.role == :user and visible_session_message?(&1)))
      |> Enum.map(&present_user_message/1)

    tools = present_tools(messages)

    assistant =
      messages
      |> Enum.reverse()
      |> Enum.find(fn message ->
        message.role == :assistant and message_content(message.payload) != ""
      end)

    assistant =
      case {assistant, tools} do
        {nil, []} ->
          []

        {nil, tools} ->
          [present_assistant_message(List.last(messages), "", tools)]

        {message, tools} ->
          [present_assistant_message(message, message_content(message.payload), tools)]
      end

    users ++ assistant
  end

  defp present_user_message(message) do
    %{
      id: message.id,
      role: :user,
      content: message_content(message.payload),
      tools: [],
      streaming: false
    }
  end

  defp visible_session_message?(message) do
    get_in(message.payload, ["metadata", "jidoka", "visibility"]) != "internal"
  end

  defp present_assistant_message(message, content, tools) do
    %{
      id: message.id,
      role: :assistant,
      content: content,
      tools: tools,
      streaming: false
    }
  end

  defp present_tools(messages) do
    messages
    |> Enum.filter(&(&1.role == :assistant))
    |> Enum.flat_map(fn message -> map_field(message.payload, :tool_calls, []) end)
    |> Enum.map(fn call ->
      id = map_field(call, :id)

      result =
        Enum.find(messages, fn message ->
          message.role == :tool and map_field(message.payload, :tool_call_id) == id
        end)

      %{
        id: id,
        name: map_field(call, :name),
        arguments: map_field(call, :arguments, %{}),
        output:
          if(result, do: map_field(result.payload, :output) || message_content(result.payload)),
        status: if(result, do: :completed)
      }
    end)
  end

  defp message_content(payload), do: Jidoka.Sessions.visible_text(payload)

  defp append_session_message(socket, agent_id, session_id, role, content) do
    message = %{
      id: "message-#{System.unique_integer([:positive, :monotonic])}",
      role: role,
      content: content,
      tools: [],
      streaming: false
    }

    append_session_message(socket, agent_id, session_id, message)
  end

  defp start_streaming_message(socket, agent_id, session_id) do
    message = %{
      id: "message-#{System.unique_integer([:positive, :monotonic])}",
      role: :assistant,
      content: "",
      tools: [],
      streaming: true
    }

    {append_session_message(socket, agent_id, session_id, message), message.id}
  end

  defp append_session_message(socket, agent_id, session_id, message) do
    update(socket, :sessions_by_agent, fn sessions_by_agent ->
      Map.update!(sessions_by_agent, agent_id, fn sessions ->
        Enum.map(sessions, fn
          %{id: ^session_id} = session ->
            title =
              if session.messages == [] and message.role == :user,
                do: conversation_title(message.content),
                else: session.title

            %{session | title: title, activity: "Now", messages: session.messages ++ [message]}

          session ->
            session
        end)
      end)
    end)
  end

  defp append_streamed_text(socket, request, text) do
    update_session_message(socket, request, fn message ->
      %{message | content: message.content <> text}
    end)
  end

  defp reset_streamed_text(socket, request) do
    update_session_message(socket, request, fn message ->
      %{message | content: "", streaming: true}
    end)
  end

  defp record_streamed_tool(socket, request, tool) do
    update_session_message(socket, request, fn message ->
      tools =
        case Enum.find_index(message.tools, &(&1.id == tool.id)) do
          nil -> message.tools ++ [tool]
          index -> List.replace_at(message.tools, index, tool)
        end

      %{message | tools: tools}
    end)
  end

  defp merge_completed_tools(socket, request, response) when is_map(response) do
    response
    |> map_field(:tool_attempts, [])
    |> Enum.reduce(socket, fn attempt, current_socket ->
      case completed_tool(attempt) do
        nil -> current_socket
        tool -> record_streamed_tool(current_socket, request, tool)
      end
    end)
  end

  defp merge_completed_tools(socket, _request, _response), do: socket

  defp completed_tool(attempt) when is_map(attempt) do
    id = map_field(attempt, :tool_call_id)
    name = map_field(attempt, :tool_name)
    arguments = map_field(attempt, :input, %{})

    if is_binary(id) and is_binary(name) and is_map(arguments) do
      %{
        id: id,
        name: name,
        arguments: arguments,
        output: map_field(attempt, :output),
        status: map_field(attempt, :status)
      }
    end
  end

  defp completed_tool(_attempt), do: nil

  defp finish_streaming_message(socket, request, content) do
    update_session_message(socket, request, fn message ->
      %{message | content: content, streaming: false}
    end)
  end

  defp final_stream_content(content, socket, request) do
    if String.trim(content) == "" do
      stream_message_content(socket, request)
    else
      content
    end
  end

  defp stream_message_content(socket, request) do
    socket.assigns.sessions_by_agent
    |> Map.get(request.agent_id, [])
    |> Enum.find_value("", fn
      %{id: session_id, messages: messages} when session_id == request.session_id ->
        Enum.find_value(messages, "", fn
          %{id: message_id, content: content} when message_id == request.message_id -> content
          _message -> nil
        end)

      _session ->
        nil
    end)
  end

  defp fail_streaming_request(socket, request, reason) do
    socket
    |> update_session_message(request, fn message ->
      content =
        if message.content == "",
          do: "The response stopped before it completed.",
          else: message.content

      %{message | content: content, streaming: false}
    end)
    |> unsubscribe_stream(request)
    |> assign(:streaming_request, nil)
    |> invoke_failed_state(reason)
  end

  defp unsubscribe_stream(socket, %{stream_topic: topic}) do
    :ok = Phoenix.PubSub.unsubscribe(Jidoka.PubSub, topic)
    socket
  end

  defp update_session_message(socket, request, update_message) do
    update(socket, :sessions_by_agent, fn sessions_by_agent ->
      Map.update(sessions_by_agent, request.agent_id, [], fn sessions ->
        Enum.map(sessions, fn
          %{id: session_id} = session when session_id == request.session_id ->
            messages =
              Enum.map(session.messages, fn
                %{id: message_id} = message when message_id == request.message_id ->
                  update_message.(message)

                message ->
                  message
              end)

            %{session | messages: messages}

          session ->
            session
        end)
      end)
    end)
  end

  defp streamed_text(data) when is_map(data) do
    chunk = Map.get(data, :chunk) || Map.get(data, "chunk") || %{}
    type = Map.get(chunk, :type) || Map.get(chunk, "type")
    text = Map.get(chunk, :text) || Map.get(chunk, "text")

    if type in [:content, "content"] and is_binary(text), do: text
  end

  defp streamed_text(_data), do: nil

  defp streamed_tool(data) when is_map(data) do
    chunk = Map.get(data, :chunk) || Map.get(data, "chunk") || %{}
    type = Map.get(chunk, :type) || Map.get(chunk, "type")
    name = Map.get(chunk, :name) || Map.get(chunk, "name")
    arguments = Map.get(chunk, :arguments) || Map.get(chunk, "arguments") || %{}
    metadata = Map.get(chunk, :metadata) || Map.get(chunk, "metadata") || %{}

    if type in [:tool_call, "tool_call"] and is_binary(name) and is_map(arguments) do
      id =
        Map.get(metadata, :id) || Map.get(metadata, "id") ||
          "#{name}:#{Map.get(metadata, :index) || Map.get(metadata, "index") || 0}"

      %{id: id, name: name, arguments: arguments}
    end
  end

  defp streamed_tool(_data), do: nil

  defp stream_id(data) when is_map(data),
    do: Map.get(data, :stream_id) || Map.get(data, "stream_id")

  defp stream_id(_data), do: nil

  defp streaming_session?(request, agent, session_id) do
    is_map(request) and not is_nil(agent) and request.agent_id == agent.id and
      request.session_id == session_id
  end

  defp tool_call_text(%{name: name, arguments: arguments}) do
    values =
      arguments
      |> Enum.sort_by(fn {key, _value} -> to_string(key) end)
      |> Enum.map_join(", ", fn {key, value} -> "#{key}: #{tool_value(value)}" end)

    "#{name}(#{values})"
  end

  defp tool_call_label(%{status: status}) when status in [:ok, "ok"], do: "Tool used"
  defp tool_call_label(_tool), do: "Tool call"

  defp tool_result_text(%{output: output}) when is_map(output) do
    case map_field(output, :value) do
      nil -> nil
      value -> "→ #{tool_value(value)}"
    end
  end

  defp tool_result_text(_tool), do: nil

  defp tool_value(value) when is_binary(value), do: value
  defp tool_value(value), do: Jason.encode!(value)

  defp map_field(map, key, default \\ nil) do
    Map.get(map, key, Map.get(map, Atom.to_string(key), default))
  end

  defp conversation_title(content) do
    content
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
    |> String.slice(0, 42)
  end

  defp interaction_form, do: interaction_form("")

  defp interaction_form(value) when is_binary(value),
    do: to_form(%{"input" => value}, as: :interaction)

  defp interaction_form(nil), do: interaction_form()

  defp interaction_form(operation) when is_map(operation) do
    value =
      operation
      |> default_input()
      |> Map.get(primary_input_key(operation), "")
      |> to_string()

    to_form(%{"input" => value}, as: :interaction)
  end

  defp interaction_input(operation, %{"input" => value}) do
    key = primary_input_key(operation)
    defaults = default_input(operation)

    if key do
      {:ok, Map.put(defaults, key, coerce_input(value, input_type(operation, key)))}
    else
      {:ok, defaults}
    end
  rescue
    _error -> {:error, :invalid_agent_input}
  end

  defp interaction_input(operation, _params), do: {:ok, default_input(operation)}

  defp operation_fields(%{"input_schema" => %{"properties" => properties}})
       when is_map(properties) do
    properties
    |> Enum.map(fn {key, schema} -> {key, schema} end)
    |> Enum.sort_by(&elem(&1, 0))
  end

  defp operation_fields(_operation), do: []

  defp primary_input_key(operation) do
    fields = operation_fields(operation)

    cond do
      Enum.any?(fields, &(elem(&1, 0) == "input")) -> "input"
      Enum.any?(fields, &(elem(&1, 0) == "message")) -> "message"
      fields != [] -> fields |> List.first() |> elem(0)
      true -> nil
    end
  end

  defp primary_input_label(operation) do
    operation
    |> primary_input_key()
    |> case do
      nil -> nil
      key -> key |> String.replace("_", " ") |> String.capitalize()
    end
  end

  defp input_type(operation, key) do
    operation
    |> operation_fields()
    |> Enum.find_value(fn
      {^key, schema} -> schema["type"]
      _field -> nil
    end)
  end

  defp coerce_input(value, type) when type in ["integer", "number"] do
    case Integer.parse(value) do
      {number, ""} -> number
      _other -> value
    end
  end

  defp coerce_input("true", "boolean"), do: true
  defp coerce_input("false", "boolean"), do: false
  defp coerce_input(value, _type), do: value

  defp interaction_button_label(operation, actions) do
    interaction_title(operation, actions)
  end

  defp interaction_title(operation, actions) do
    operation
    |> target_name(actions)
    |> case do
      name when is_binary(name) and name != "" ->
        name |> String.replace(["_", "-"], " ") |> String.capitalize()

      _name ->
        "Run"
    end
  end

  defp operation_form(agent_id, operation) do
    %{
      "agent_id" => agent_id || "",
      "signal_type" => (operation && operation["signal_type"]) || "",
      "input" => operation |> default_input() |> encode_json()
    }
    |> to_form(as: :operation)
  end

  defp revision_form(nil), do: revision_form("{}", "preserve")

  defp revision_form(agent) when is_map(agent) do
    revision_form(encode_json(agent.stored.document), "preserve")
  end

  defp revision_form(json, policy) do
    to_form(%{"json" => json, "state_policy" => policy}, as: :revision)
  end

  defp activation_form(nil), do: to_form(%{"activation" => "lazy"}, as: :intent)

  defp activation_form(agent) do
    to_form(%{"activation" => Atom.to_string(agent.stored.activation)}, as: :intent)
  end

  defp restore_form(version) do
    to_form(
      %{
        "definition_version" => if(version, do: Integer.to_string(version), else: ""),
        "state_policy" => "preserve"
      },
      as: :restore
    )
  end

  defp default_input(%{"input_schema" => %{"properties" => properties}})
       when is_map(properties) do
    Map.new(properties, fn {key, schema} ->
      {key, example_value(key, schema["type"])}
    end)
  end

  defp default_input(_operation), do: %{}

  defp example_value("message", _type), do: "Hello, Jidoka."
  defp example_value("query", _type), do: "What can you do?"
  defp example_value(_key, "integer"), do: 1
  defp example_value(_key, "number"), do: 1
  defp example_value(_key, "boolean"), do: true
  defp example_value(_key, type) when type in ["array", "list"], do: []
  defp example_value(_key, _type), do: ""

  defp decode_json_object(json, label) do
    case Jason.decode(json) do
      {:ok, value} when is_map(value) ->
        {:ok, value}

      {:ok, _other} ->
        {:error, "#{label} must be one JSON object."}

      {:error, error} ->
        {:error, "#{label} is not valid JSON: #{Exception.message(error)}"}
    end
  end

  defp activation("eager"), do: {:ok, :eager}
  defp activation("lazy"), do: {:ok, :lazy}
  defp activation(_value), do: {:error, :invalid_agent_activation}

  defp state_policy("preserve"), do: {:ok, :preserve}
  defp state_policy("reset"), do: {:ok, :reset}
  defp state_policy(_value), do: {:error, :invalid_agent_state_policy}

  defp document_form(json \\ nil) do
    to_form(%{"json" => json || default_document_json()}, as: :document)
  end

  defp bot_form(values), do: to_form(values, as: :bot)

  defp default_bot_values(options) do
    definition = List.first(options["definitions"] || [])

    %{
      "id" => "new-bot",
      "name" => "New Bot",
      "description" => "A catalog-backed AI bot.",
      "prompt" => "Answer briefly and clearly.",
      "model" => "openai:gpt-6.1-sol",
      "definition_id" => if(definition, do: definition["selection_key"], else: ""),
      "capabilities" => [],
      "desired_state" => "disabled",
      "activation" => "lazy"
    }
  end

  defp bot_definition_options(options),
    do: Enum.map(options["definitions"], &{&1["label"], &1["selection_key"]})

  defp bot_capability_options(options) do
    Enum.map(options["capabilities"], fn capability ->
      {"#{capability["label"]} · #{capability["kind"]}", capability["selection_key"]}
    end)
  end

  defp bot_error(errors, field), do: errors |> Map.get(field, []) |> List.first()

  defp default_document_json do
    with {:ok, document} <-
           Jidoka.instantiate_agent("jidoka/agents/greeter", %{
             id: "new-agent",
             name: "New Agent",
             description: "A new data-defined Agent."
           }) do
      encode_json(document)
    else
      _error -> "{}"
    end
  end

  defp encode_json(value), do: Jason.encode!(value, pretty: true)

  defp result_text(response) when is_binary(response), do: response

  defp result_text(%{output: output}) when is_binary(output), do: output

  defp result_text(%{"last_response" => response}) when is_binary(response), do: response
  defp result_text(%{"answer" => answer}) when is_binary(answer), do: answer

  defp result_text(response) when is_map(response) do
    case Jason.encode(response, pretty: true) do
      {:ok, json} -> fenced_code(json, "json")
      {:error, _reason} -> fenced_code(inspect(response, pretty: true, limit: 40), "elixir")
    end
  end

  defp result_text(response),
    do: fenced_code(inspect(response, pretty: true, limit: 40), "elixir")

  defp fenced_code(code, language), do: "````#{language}\n#{code}\n````"

  defp error_message(error) when is_exception(error), do: Exception.message(error)
  defp error_message(reason) when is_binary(reason), do: reason
  defp error_message(reason), do: "Agent command failed: #{inspect(reason)}"

  defp partial_success_message(id, reason) do
    "Agent #{id} was created and enabled, but Runtime could not materialize it: #{error_message(reason)}"
  end

  defp lifecycle_success_message(id, :hibernate), do: "Agent #{id} is hibernated."
  defp lifecycle_success_message(id, :thaw), do: "Agent #{id} is running."

  defp lifecycle_error_message(:hibernate, reason),
    do: "Agent Hibernate failed: #{error_message(reason)}"

  defp lifecycle_error_message(:thaw, reason),
    do: "Agent Thaw failed: #{error_message(reason)}"

  defp enable_available?(%{stored: %{enabled: false, definition_status: :ready}}), do: true
  defp enable_available?(_agent), do: false

  defp disable_available?(%{stored: %{enabled: true}}), do: true
  defp disable_available?(_agent), do: false

  defp definition_commands_available?(%{
         stored: %{enabled: false, definition_status: :ready}
       }),
       do: true

  defp definition_commands_available?(_agent), do: false

  defp hibernate_available?(%{
         stored: %{enabled: true, definition_status: :ready},
         runtime: %{lifecycle: lifecycle}
       })
       when lifecycle in [:running, :dormant],
       do: true

  defp hibernate_available?(_agent), do: false

  defp thaw_available?(%{
         stored: %{enabled: true, definition_status: :ready},
         runtime: %{lifecycle: :hibernated}
       }),
       do: true

  defp thaw_available?(_agent), do: false

  defp response_for(nil, _responses), do: nil
  defp response_for(agent, responses), do: responses[agent.id]

  defp operation_label(%{"signal_type" => signal_type} = operation) do
    "#{signal_type} · #{target_id(operation)}"
  end

  defp operation_kind(%{"kind" => kind}), do: String.capitalize(kind)
  defp operation_kind(_operation), do: "Operation"

  defp target_id(operation),
    do: operation["action_id"] || operation["target_id"] || "unbound"

  defp target_version(operation),
    do: operation["action_version"] || operation["target_version"] || 1

  defp target_name(operation, actions) do
    case action_for(operation, actions) do
      %{"name" => name} -> name
      _other -> operation["name"] || target_id(operation)
    end
  end

  defp action_for(operation, actions) do
    Enum.find(
      actions,
      &(&1["id"] == target_id(operation) and &1["vsn"] == target_version(operation))
    )
  end

  defp changed_fields(left, right) do
    left
    |> Map.keys()
    |> Kernel.++(Map.keys(right))
    |> Enum.uniq()
    |> Enum.filter(&(left[&1] !== right[&1]))
    |> Enum.sort()
  end

  defp definition_history_dom_id(entry), do: "definition-version-#{entry.definition_version}"
  defp event_history_dom_id(entry), do: "agent-event-#{entry.stream_version}"
  defp event_label("agent.created"), do: "Created"
  defp event_label("agent.revised"), do: "Definition revised"
  defp event_label("agent.enabled"), do: "Enabled"
  defp event_label("agent.disabled"), do: "Disabled"
  defp event_label("agent.archived"), do: "Archived"
  defp event_label("agent.activation_changed"), do: "Activation changed"
  defp event_label("agent.definition_prepared"), do: "Definition prepared"
  defp event_label(event_type), do: event_type

  defp event_time(%DateTime{} = value), do: Calendar.strftime(value, "%Y-%m-%d %H:%M:%S UTC")
  defp event_time(value), do: to_string(value)

  defp agent_path("new", _panel), do: ~p"/agents/new"
  defp agent_path(id, "stored"), do: ~p"/agents/#{id}"
  defp agent_path(id, panel), do: ~p"/agents/#{id}/#{panel}"
end
