defmodule JidokaWeb.Admin.DashboardLive do
  @moduledoc false

  use JidokaWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Admin")
     |> assign(:current_scope, nil)
     |> assign(:selected_inbox_agent_id, nil)
     |> assign(:selected_inbox_item_id, nil)
     |> load_dashboard()}
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    {:noreply,
     socket
     |> load_dashboard()
     |> put_flash(:info, "Admin data refreshed.")}
  end

  def handle_event(
        "agent-command",
        %{"agent" => agent_id, "command" => command},
        socket
      ) do
    result = run_agent_command(agent_id, command)
    socket = load_dashboard(socket)

    case result do
      {:ok, _agent} ->
        {:noreply, put_flash(socket, :info, command_success_message(agent_id, command))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, command_error_message(agent_id, reason))}
    end
  end

  def handle_event("agent-command", _params, socket) do
    {:noreply, put_flash(socket, :error, "The Agent command is invalid.")}
  end

  def handle_event("select-inbox", %{"agent" => agent_id}, socket) do
    case Enum.find(socket.assigns.agents, &(&1.id == agent_id)) do
      nil ->
        {:noreply, put_flash(socket, :error, "The Agent inbox is unavailable.")}

      agent ->
        {:noreply,
         socket
         |> assign(:selected_inbox_agent_id, agent.id)
         |> assign(:selected_inbox_item_id, nil)
         |> load_inbox(agent)}
    end
  end

  def handle_event("select-inbox", _params, socket) do
    {:noreply, put_flash(socket, :error, "The Agent inbox selection is invalid.")}
  end

  def handle_event("select-inbox-item", %{"item" => item_id}, socket) do
    if Enum.any?(socket.assigns.inbox_items, &(&1.id == item_id)) do
      {:noreply, load_inbox_item(socket, item_id)}
    else
      {:noreply, put_flash(socket, :error, "The Inbox item is unavailable.")}
    end
  end

  def handle_event("select-inbox-item", _params, socket) do
    {:noreply, put_flash(socket, :error, "The Inbox item selection is invalid.")}
  end

  defp load_dashboard(socket) do
    health = Jidoka.system_health()

    case Jidoka.list_agents() do
      {:ok, agents} ->
        agents = Enum.sort_by(agents, &{String.downcase(&1.name), &1.id})
        selected_agent = selected_inbox_agent(agents, socket.assigns.selected_inbox_agent_id)

        socket
        |> assign(:health, health)
        |> assign(:agents, agents)
        |> assign(:agent_counts, agent_counts(agents))
        |> assign(:selected_inbox_agent_id, selected_agent && selected_agent.id)
        |> load_inbox(selected_agent)

      {:error, reason} ->
        socket
        |> assign(:health, health)
        |> assign(:agents, [])
        |> assign(:agent_counts, agent_counts([]))
        |> clear_inbox()
        |> put_flash(:error, "Agents could not load: #{error_message(reason)}")
    end
  end

  defp selected_inbox_agent([], _selected_id), do: nil

  defp selected_inbox_agent(agents, selected_id) do
    Enum.find(agents, &(&1.id == selected_id)) || List.first(agents)
  end

  defp load_inbox(socket, nil), do: clear_inbox(socket)

  defp load_inbox(socket, agent) do
    with {:ok, inbox} <- Jidoka.get_inbox(agent.id),
         {:ok, items} <- Jidoka.list_inbox_items(agent.id, limit: 50) do
      selected_item =
        Enum.find(items, &(&1.id == socket.assigns.selected_inbox_item_id)) || List.first(items)

      socket
      |> assign(:selected_inbox_agent, agent)
      |> assign(:selected_inbox_agent_id, agent.id)
      |> assign(:inbox, inbox)
      |> assign(:inbox_items, items)
      |> assign(:inbox_state_counts, inbox_state_counts(items))
      |> assign(:inbox_error, nil)
      |> load_inbox_item(selected_item && selected_item.id)
    else
      {:error, reason} ->
        socket
        |> assign(:selected_inbox_agent, agent)
        |> assign(:selected_inbox_agent_id, agent.id)
        |> assign(:inbox, nil)
        |> assign(:inbox_items, [])
        |> assign(:inbox_state_counts, inbox_state_counts([]))
        |> assign(:selected_inbox_item, nil)
        |> assign(:selected_inbox_item_id, nil)
        |> assign(:selected_inbox_item_json, nil)
        |> assign(:inbox_error, error_message(reason))
    end
  end

  defp load_inbox_item(socket, nil) do
    socket
    |> assign(:selected_inbox_item, nil)
    |> assign(:selected_inbox_item_id, nil)
    |> assign(:selected_inbox_item_json, nil)
  end

  defp load_inbox_item(socket, item_id) do
    case Jidoka.get_inbox_item(item_id) do
      {:ok, item} ->
        socket
        |> assign(:selected_inbox_item, item)
        |> assign(:selected_inbox_item_id, item.id)
        |> assign(:selected_inbox_item_json, encode_envelope(item.envelope))

      {:error, reason} ->
        socket
        |> assign(:selected_inbox_item, nil)
        |> assign(:selected_inbox_item_id, nil)
        |> assign(:selected_inbox_item_json, nil)
        |> assign(:inbox_error, error_message(reason))
    end
  end

  defp clear_inbox(socket) do
    socket
    |> assign(:selected_inbox_agent, nil)
    |> assign(:selected_inbox_agent_id, nil)
    |> assign(:inbox, nil)
    |> assign(:inbox_items, [])
    |> assign(:inbox_state_counts, inbox_state_counts([]))
    |> assign(:selected_inbox_item, nil)
    |> assign(:selected_inbox_item_id, nil)
    |> assign(:selected_inbox_item_json, nil)
    |> assign(:inbox_error, nil)
  end

  defp inbox_state_counts(items) do
    Enum.frequencies_by(items, & &1.state)
  end

  defp inbox_state_count(counts, state), do: Map.get(counts, state, 0)

  defp encode_envelope(envelope) do
    case Jason.encode(envelope, pretty: true) do
      {:ok, json} -> json
      {:error, _reason} -> inspect(envelope, pretty: true, limit: :infinity)
    end
  end

  defp run_agent_command(agent_id, "enable") do
    with {:ok, agent} <- Jidoka.get_agent(agent_id),
         do:
           Jidoka.enable_agent(agent_id,
             expected_stream_version: agent.stored.stream_version
           )
  end

  defp run_agent_command(agent_id, "disable") do
    with {:ok, agent} <- Jidoka.get_agent(agent_id),
         do:
           Jidoka.disable_agent(agent_id,
             expected_stream_version: agent.stored.stream_version
           )
  end

  defp run_agent_command(agent_id, "hibernate"), do: Jidoka.hibernate_agent(agent_id)
  defp run_agent_command(agent_id, "thaw"), do: Jidoka.thaw_agent(agent_id)
  defp run_agent_command(_agent_id, _command), do: {:error, :invalid_agent_command}

  defp agent_counts(agents) do
    %{
      total: length(agents),
      enabled: Enum.count(agents, & &1.stored.enabled),
      running: Enum.count(agents, &(&1.runtime.lifecycle == :running)),
      attention: Enum.count(agents, &(&1.status in [:pending, :unavailable]))
    }
  end

  defp command_available?(%{stored: %{enabled: false, definition_status: :ready}}, "enable"),
    do: true

  defp command_available?(%{stored: %{enabled: true}}, "disable"), do: true

  defp command_available?(
         %{
           stored: %{enabled: true, definition_status: :ready},
           runtime: %{lifecycle: lifecycle}
         },
         "hibernate"
       )
       when lifecycle in [:running, :dormant],
       do: true

  defp command_available?(
         %{
           stored: %{enabled: true, definition_status: :ready},
           runtime: %{lifecycle: :hibernated}
         },
         "thaw"
       ),
       do: true

  defp command_available?(_agent, _command), do: false

  defp health_value(map, key, default \\ "Unavailable")

  defp health_value(map, key, default) when is_map(map),
    do: Map.get(map, key, default)

  defp health_value(_map, _key, default), do: default

  defp status_label(value) when is_atom(value), do: value |> Atom.to_string() |> status_label()
  defp status_label(value) when is_binary(value), do: String.replace(value, "_", " ")
  defp status_label(_value), do: "unknown"

  defp status_class(value)
       when value in [:healthy, :running, :active, :available, :completed, "healthy", "ready"],
       do: "success"

  defp status_class(value)
       when value in [
              :degraded,
              :pending,
              :dormant,
              :paused,
              :dead_letter,
              "degraded",
              "pending"
            ],
       do: "warning"

  defp status_class(value) when value in [:saved, :hibernated, :claimed],
    do: "info"

  defp status_class(_value), do: "danger"

  defp projection_status(storage) do
    case health_value(health_value(storage, :projection, %{}), :matches_replay, nil) do
      true -> :healthy
      false -> :unhealthy
      nil -> :unknown
    end
  end

  defp command_success_message(agent_id, command),
    do: "Agent #{agent_id} command completed: #{command}."

  defp command_error_message(agent_id, reason),
    do: "Agent #{agent_id} command failed: #{error_message(reason)}"

  defp format_datetime(nil), do: "Never"

  defp format_datetime(%DateTime{} = datetime),
    do: Calendar.strftime(datetime, "%Y-%m-%d %H:%M:%S UTC")

  defp format_datetime(value), do: to_string(value)

  defp error_message(error) when is_exception(error), do: Exception.message(error)
  defp error_message(reason) when is_binary(reason), do: reason
  defp error_message(reason), do: inspect(reason)
end
