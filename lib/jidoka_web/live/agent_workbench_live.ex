defmodule JidokaWeb.AgentWorkbenchLive do
  use JidokaWeb, :live_view

  alias Jidoka.Seeds
  import JidokaWeb.AgentWorkbenchLive.Components

  @panels ~w(definition derived runtime)

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Agent workbench")
      |> assign(:actions, Jidoka.actions())
      |> assign(:document_form, document_form())
      |> assign(:operation_form, operation_form(nil, nil))
      |> assign(:panel, "definition")
      |> assign(:selected_id, "new")
      |> assign(:selected_agent, nil)
      |> assign(:selected_operation, nil)
      |> assign(:responses, %{})
      |> load_agents()

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, select_agent(socket, params["agent"], params["panel"])}
  end

  @impl true
  def handle_event("create-document", %{"document" => %{"json" => json}}, socket) do
    result =
      with {:ok, document} <- decode_document(json),
           do: Jidoka.create_agent(document)

    case result do
      {:ok, agent} ->
        created(socket, agent)

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:document_form, document_form(json))
         |> put_flash(:error, error_message(reason))}
    end
  end

  def handle_event("select-operation", %{"operation" => %{"signal_type" => signal_type}}, socket) do
    operation = find_operation(socket.assigns.selected_agent, signal_type)

    {:noreply,
     socket
     |> assign(:selected_operation, operation)
     |> assign(:operation_form, operation_form(socket.assigns.selected_id, operation))}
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
      with {:ok, input} <- decode_operation_input(input),
           %{} <- find_operation(socket.assigns.selected_agent, signal_type),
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
        {:noreply, put_flash(socket, :error, error_message(reason))}

      _other ->
        {:noreply, put_flash(socket, :error, error_message(:unknown_operation))}
    end
  end

  defp created(socket, agent) do
    socket =
      socket
      |> put_flash(:info, "#{agent.name} is stored in the topology.")
      |> assign(:document_form, document_form())
      |> load_agents()
      |> push_patch(to: agent_path(agent.id, "definition"))

    {:noreply, socket}
  end

  defp load_agents(socket) do
    case Jidoka.list_agents() do
      {:ok, records} ->
        agents = Enum.map(records, &present/1)

        socket
        |> assign(:agents, agents)
        |> assign(:agent_count, length(agents))
        |> assign(:agent_views, Map.new(agents, &{&1.id, &1}))
        |> assign(:agents_empty?, agents == [])
        |> load_topology()

      {:error, reason} ->
        socket
        |> assign(:agents, [])
        |> assign(:agent_count, 0)
        |> assign(:agent_views, %{})
        |> assign(:agents_empty?, true)
        |> load_topology()
        |> put_flash(:error, error_message(reason))
    end
  end

  defp load_topology(socket) do
    case Jidoka.status() do
      %{"status" => _status} = status ->
        assign(socket, :topology, topology_view(status))

      {:error, reason} ->
        socket
        |> assign(:topology, unavailable_topology())
        |> put_flash(:error, error_message(reason))

      _other ->
        assign(socket, :topology, unavailable_topology())
    end
  end

  defp select_agent(socket, requested_id, requested_panel) do
    panel = if requested_panel in @panels, do: requested_panel, else: "definition"

    id =
      cond do
        requested_id == "new" ->
          "new"

        is_binary(requested_id) and Map.has_key?(socket.assigns.agent_views, requested_id) ->
          requested_id

        socket.assigns.agents == [] ->
          "new"

        true ->
          hd(socket.assigns.agents).id
      end

    case socket.assigns.agent_views[id] do
      nil ->
        socket
        |> assign(:selected_id, "new")
        |> assign(:selected_agent, nil)
        |> assign(:selected_operation, nil)
        |> assign(:operation_form, operation_form(nil, nil))
        |> assign(:panel, panel)

      agent ->
        operation = List.first(agent.operations)

        socket
        |> assign(:selected_id, id)
        |> assign(:selected_agent, agent)
        |> assign(:selected_operation, operation)
        |> assign(:operation_form, operation_form(id, operation))
        |> assign(:panel, panel)
    end
  end

  defp refresh_selected_agent(%{assigns: %{selected_id: "new"}} = socket), do: socket

  defp refresh_selected_agent(socket) do
    case socket.assigns.agent_views[socket.assigns.selected_id] do
      nil -> select_agent(socket, nil, socket.assigns.panel)
      agent -> assign(socket, :selected_agent, agent)
    end
  end

  defp present(record) do
    %{
      id: record.id,
      name: record.name,
      description: record.description,
      status: record.status,
      operations: record.operations,
      definition: record.document,
      derived: %{
        "type" => "jidoka.agent.contract",
        "version" => 1,
        "id" => record.id,
        "schema" => record.schema,
        "operations" => record.operations
      },
      runtime: %{
        "status" => Atom.to_string(record.status),
        "enabled" => record.enabled,
        "activation" => Atom.to_string(record.activation),
        "state" => record.state,
        "error" => record.error
      }
    }
  end

  defp find_operation(nil, _signal_type), do: nil

  defp find_operation(agent, signal_type) do
    Enum.find(agent.operations, &(&1["signal_type"] == signal_type))
  end

  defp operation_form(agent_id, operation) do
    %{
      "agent_id" => agent_id || "",
      "signal_type" => (operation && operation["signal_type"]) || "",
      "input" => operation |> default_input() |> encode_json()
    }
    |> to_form(as: :operation)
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

  defp decode_document(json) do
    case Jason.decode(json) do
      {:ok, document} when is_map(document) ->
        {:ok, document}

      {:ok, _other} ->
        {:error, "Agent definition must be one JSON object."}

      {:error, error} ->
        {:error, "Agent definition is not valid JSON: #{Exception.message(error)}"}
    end
  end

  defp decode_operation_input(json) do
    case Jason.decode(json) do
      {:ok, input} when is_map(input) ->
        {:ok, input}

      {:ok, _other} ->
        {:error, "Operation input must be one JSON object."}

      {:error, error} ->
        {:error, "Operation input is not valid JSON: #{Exception.message(error)}"}
    end
  end

  defp document_form(json \\ nil) do
    to_form(%{"json" => json || default_document_json()}, as: :document)
  end

  defp default_document_json do
    with {:ok, document} <- Seeds.agent_document("alice") do
      document
      |> Map.put("id", "new-agent")
      |> Map.put("name", "New Agent")
      |> Map.put("description", "A new data-defined Agent.")
      |> put_in(["initial_state", "label"], "New Agent")
      |> encode_json()
    else
      _error -> "{}"
    end
  end

  defp encode_json(value), do: Jason.encode!(value, pretty: true)

  defp result_text(%Jido.Agent{state: %{data: state}}) when is_map(state) do
    state["last_response"] || state["answer"] ||
      fenced_code(inspect(state, pretty: true, limit: 40), "elixir")
  end

  defp result_text(response) when is_binary(response), do: response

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
  defp error_message(reason), do: "Agent operation failed: #{inspect(reason)}"

  defp response_for(nil, _responses), do: nil
  defp response_for(agent, responses), do: responses[agent.id]

  defp operation_label(%{"signal_type" => signal_type} = operation) do
    "#{signal_type} · #{target_id(operation)}"
  end

  defp operation_kind(%{"kind" => kind}), do: String.capitalize(kind)
  defp operation_kind(_operation), do: "Operation"

  defp target_id(operation), do: operation["action_id"] || "unbound"

  defp target_name(operation, actions) do
    case Enum.find(actions, &(&1["id"] == target_id(operation))) do
      %{"name" => name} -> name
      _other -> operation["name"] || target_id(operation)
    end
  end

  defp topology_readiness(topology), do: topology["readiness"] || %{}

  defp topology_view(status) do
    %{
      "id" => "jidoka",
      "revision" => status["target_revision"],
      "activation" => status["activation"],
      "readiness" => %{
        "status" => status["status"],
        "ready" => status["ready"],
        "active_members" => status["active_members"],
        "dormant_members" => status["dormant_members"]
      }
    }
  end

  defp unavailable_topology do
    %{
      "id" => "jidoka",
      "revision" => 0,
      "activation" => "unknown",
      "readiness" => %{
        "status" => "unavailable",
        "ready" => false,
        "active_members" => 0,
        "dormant_members" => 0
      }
    }
  end

  defp agent_path(id, panel), do: ~p"/agents?#{[agent: id, panel: panel]}"
end
