defmodule JidokaWeb.ActorWorkbenchLive do
  use JidokaWeb, :live_view

  alias Jidoka.Seeds
  import JidokaWeb.ActorWorkbenchLive.Components

  @panels ~w(stored derived runtime)

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Actor workbench")
      |> assign(:actions, Jidoka.actions())
      |> assign(:document_form, document_form())
      |> assign(:operation_form, operation_form(nil, nil))
      |> assign(:panel, "stored")
      |> assign(:selected_id, "new")
      |> assign(:selected_actor, nil)
      |> assign(:selected_operation, nil)
      |> assign(:responses, %{})
      |> load_actors()

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, select_actor(socket, params["actor"], params["panel"])}
  end

  @impl true
  def handle_event("create-actor", %{"document" => %{"json" => json}}, socket) do
    result =
      with {:ok, document} <- decode_json_object(json, "Actor document"),
           do: Jidoka.create_and_enable_actor(document)

    case result do
      {:ok, actor} ->
        created(socket, actor)

      {:error, {:actor_enabled_but_not_materialized, id, reason}} ->
        partially_created(socket, id, json, reason)

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:document_form, document_form(json))
         |> put_flash(:error, error_message(reason))}
    end
  end

  def handle_event("select-operation", %{"operation" => %{"signal_type" => signal_type}}, socket) do
    operation = find_operation(socket.assigns.selected_actor, signal_type)

    {:noreply,
     socket
     |> assign(:selected_operation, operation)
     |> assign(:operation_form, operation_form(socket.assigns.selected_id, operation))}
  end

  def handle_event(
        "invoke",
        %{
          "operation" => %{
            "actor_id" => actor_id,
            "signal_type" => signal_type,
            "input" => input
          }
        },
        socket
      ) do
    result =
      with {:ok, input} <- decode_json_object(input, "Operation input"),
           %{} <- find_operation(socket.assigns.selected_actor, signal_type),
           do: Jidoka.call(actor_id, signal_type, input)

    case result do
      {:ok, response} ->
        socket =
          socket
          |> assign(
            :responses,
            Map.put(socket.assigns.responses, actor_id, result_text(response))
          )
          |> load_actors()
          |> refresh_selected_actor()

        {:noreply, socket}

      {:error, reason} ->
        invoke_failed(socket, reason)

      _other ->
        invoke_failed(socket, :unknown_operation)
    end
  end

  def handle_event(
        "hibernate-actor",
        _params,
        %{assigns: %{selected_actor: %{id: id}}} = socket
      ) do
    lifecycle_action(socket, id, :hibernate)
  end

  def handle_event("thaw-actor", _params, %{assigns: %{selected_actor: %{id: id}}} = socket) do
    lifecycle_action(socket, id, :thaw)
  end

  def handle_event(event, _params, socket)
      when event in ["hibernate-actor", "thaw-actor"] do
    {:noreply, put_flash(socket, :error, "Select an Actor before changing Runtime lifecycle.")}
  end

  defp created(socket, actor) do
    socket =
      socket
      |> put_flash(:info, "#{actor.name} was validated, created, and enabled.")
      |> assign(:document_form, document_form())
      |> load_actors()
      |> push_patch(to: actor_path(actor.id, "stored"))

    {:noreply, socket}
  end

  defp partially_created(socket, id, json, reason) do
    socket =
      socket
      |> assign(:document_form, document_form(json))
      |> load_actors()
      |> select_actor(id, "stored")
      |> put_flash(:error, partial_success_message(id, reason))
      |> push_patch(to: actor_path(id, "stored"))

    {:noreply, socket}
  end

  defp invoke_failed(socket, reason) do
    socket =
      socket
      |> load_actors()
      |> refresh_selected_actor()
      |> put_flash(:error, error_message(reason))

    {:noreply, socket}
  end

  defp lifecycle_action(socket, id, action) do
    result =
      case action do
        :hibernate -> Jidoka.hibernate_actor(id)
        :thaw -> Jidoka.thaw_actor(id)
      end

    socket =
      socket
      |> load_actors()
      |> refresh_selected_actor()

    case result do
      {:ok, _actor} ->
        {:noreply, put_flash(socket, :info, lifecycle_success_message(id, action))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, lifecycle_error_message(action, reason))}
    end
  end

  defp load_actors(socket) do
    case Jidoka.list_actors() do
      {:ok, actors} ->
        socket
        |> assign(:actors, actors)
        |> load_topology()

      {:error, reason} ->
        socket
        |> assign(:actors, [])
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

  defp select_actor(socket, requested_id, requested_panel) do
    panel = if requested_panel in @panels, do: requested_panel, else: "stored"

    id =
      cond do
        requested_id == "new" ->
          "new"

        is_binary(requested_id) and actor_for(socket.assigns.actors, requested_id) ->
          requested_id

        socket.assigns.actors == [] ->
          "new"

        true ->
          hd(socket.assigns.actors).id
      end

    case actor_for(socket.assigns.actors, id) do
      nil ->
        socket
        |> assign(:selected_id, "new")
        |> assign(:selected_actor, nil)
        |> assign(:selected_operation, nil)
        |> assign(:operation_form, operation_form(nil, nil))
        |> assign(:panel, panel)

      actor ->
        operation = List.first(actor.derived.operations)

        socket
        |> assign(:selected_id, id)
        |> assign(:selected_actor, actor)
        |> assign(:selected_operation, operation)
        |> assign(:operation_form, operation_form(id, operation))
        |> assign(:panel, panel)
    end
  end

  defp refresh_selected_actor(%{assigns: %{selected_id: "new"}} = socket), do: socket

  defp refresh_selected_actor(socket) do
    case actor_for(socket.assigns.actors, socket.assigns.selected_id) do
      nil -> select_actor(socket, nil, socket.assigns.panel)
      actor -> assign(socket, :selected_actor, actor)
    end
  end

  defp actor_for(actors, id), do: Enum.find(actors, &(&1.id == id))

  defp find_operation(nil, _signal_type), do: nil

  defp find_operation(actor, signal_type) do
    Enum.find(actor.derived.operations, &(&1["signal_type"] == signal_type))
  end

  defp operation_form(actor_id, operation) do
    %{
      "actor_id" => actor_id || "",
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

  defp document_form(json \\ nil) do
    to_form(%{"json" => json || default_document_json()}, as: :document)
  end

  defp default_document_json do
    with {:ok, document} <- Seeds.actor_document("alice") do
      document
      |> Map.put("id", "new-actor")
      |> Map.put("name", "New Actor")
      |> Map.put("description", "A new data-defined Actor.")
      |> put_in(["initial_state", "label"], "New Actor")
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
  defp error_message(reason), do: "Actor operation failed: #{inspect(reason)}"

  defp partial_success_message(id, reason) do
    "Actor #{id} was created and enabled, but Runtime could not materialize it: #{error_message(reason)}"
  end

  defp lifecycle_success_message(id, :hibernate), do: "Actor #{id} is hibernated."
  defp lifecycle_success_message(id, :thaw), do: "Actor #{id} is running."

  defp lifecycle_error_message(:hibernate, reason),
    do: "Actor Hibernate failed: #{error_message(reason)}"

  defp lifecycle_error_message(:thaw, reason),
    do: "Actor Thaw failed: #{error_message(reason)}"

  defp hibernate_available?(%{
         stored: %{enabled: true, definition_status: :ready},
         runtime: %{lifecycle: lifecycle}
       })
       when lifecycle in [:running, :dormant],
       do: true

  defp hibernate_available?(_actor), do: false

  defp thaw_available?(%{
         stored: %{enabled: true, definition_status: :ready},
         runtime: %{lifecycle: :hibernated}
       }),
       do: true

  defp thaw_available?(_actor), do: false

  defp response_for(nil, _responses), do: nil
  defp response_for(actor, responses), do: responses[actor.id]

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

  defp actor_path(id, panel), do: ~p"/actors?#{[actor: id, panel: panel]}"
end
