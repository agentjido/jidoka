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
      |> assign(:revision_form, revision_form(nil))
      |> assign(:activation_form, activation_form(nil))
      |> assign(:restore_form, restore_form(nil))
      |> assign(:panel, "stored")
      |> assign(:selected_id, "new")
      |> assign(:selected_actor, nil)
      |> assign(:selected_operation, nil)
      |> assign(:definition_history, [])
      |> assign(:event_history, [])
      |> assign(:comparison, nil)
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

  def handle_event("enable-actor", _params, socket) do
    actor_command(socket, "Actor enabled.", fn actor ->
      Jidoka.enable_actor(actor.id, expected_stream_version: actor.stored.stream_version)
    end)
  end

  def handle_event("disable-actor", _params, socket) do
    actor_command(socket, "Actor disabled.", fn actor ->
      Jidoka.disable_actor(actor.id, expected_stream_version: actor.stored.stream_version)
    end)
  end

  def handle_event("set-activation", %{"intent" => %{"activation" => value}}, socket) do
    with {:ok, activation} <- activation(value) do
      actor_command(socket, "Activation intent updated.", fn actor ->
        Jidoka.set_actor_activation(actor.id, activation,
          expected_stream_version: actor.stored.stream_version
        )
      end)
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  def handle_event(
        "revise-actor",
        %{"revision" => %{"json" => json, "state_policy" => policy}},
        socket
      ) do
    with {:ok, document} <- decode_json_object(json, "Actor definition"),
         {:ok, state_policy} <- state_policy(policy) do
      actor_command(socket, "Actor definition revised.", fn actor ->
        Jidoka.revise_actor(actor.id, document,
          expected_stream_version: actor.stored.stream_version,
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
           socket.assigns.selected_actor do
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
      actor_command(socket, "Historical definition restored as a new head.", fn actor ->
        Jidoka.restore_actor(actor.id, version,
          expected_stream_version: actor.stored.stream_version,
          state_policy: state_policy
        )
      end)
    else
      _other -> {:noreply, put_flash(socket, :error, "Select a valid restore request.")}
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
           true <- actor_id == socket.assigns.selected_id,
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
      when event in ["enable-actor", "disable-actor", "hibernate-actor", "thaw-actor"] do
    {:noreply, put_flash(socket, :error, "Select an Actor before you run this command.")}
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

  defp actor_command(%{assigns: %{selected_actor: nil}} = socket, _message, _command) do
    {:noreply, put_flash(socket, :error, "Select an Actor before you run this command.")}
  end

  defp actor_command(socket, message, command) do
    actor = socket.assigns.selected_actor

    case command.(actor) do
      {:ok, _actor} ->
        {:noreply,
         socket
         |> reload_selected_actor(actor.id)
         |> put_flash(:info, message)}

      {:error, reason} ->
        {:noreply,
         socket
         |> reload_selected_actor(actor.id)
         |> put_flash(:error, error_message(reason))}

      :ok ->
        {:noreply,
         socket
         |> reload_selected_actor(actor.id)
         |> put_flash(:info, message)}
    end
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

    socket = reload_selected_actor(socket, id)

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
        |> stream(:actors, actors, reset: true, dom_id: &actor_dom_id/1)

      {:error, reason} ->
        socket
        |> assign(:actors, [])
        |> stream(:actors, [], reset: true, dom_id: &actor_dom_id/1)
        |> put_flash(:error, error_message(reason))
    end
  end

  defp select_actor(socket, requested_id, requested_panel) do
    panel = if requested_panel in @panels, do: requested_panel, else: "stored"

    case actor_for(socket.assigns.actors, requested_id) do
      nil ->
        socket
        |> assign(:selected_id, "new")
        |> assign(:selected_actor, nil)
        |> assign(:selected_operation, nil)
        |> assign(:operation_form, operation_form(nil, nil))
        |> assign(:revision_form, revision_form(nil))
        |> assign(:activation_form, activation_form(nil))
        |> assign(:restore_form, restore_form(nil))
        |> assign(:definition_history, [])
        |> assign(:event_history, [])
        |> assign(:comparison, nil)
        |> assign(:panel, panel)
        |> stream(:definition_history, [], reset: true, dom_id: &definition_history_dom_id/1)
        |> stream(:event_history, [], reset: true, dom_id: &event_history_dom_id/1)

      actor ->
        operation = List.first(actor.derived.operations)

        socket
        |> assign(:selected_id, actor.id)
        |> assign(:selected_actor, actor)
        |> assign(:selected_operation, operation)
        |> assign(:operation_form, operation_form(actor.id, operation))
        |> assign(:revision_form, revision_form(actor))
        |> assign(:activation_form, activation_form(actor))
        |> assign(:restore_form, restore_form(nil))
        |> assign(:comparison, nil)
        |> assign(:panel, panel)
        |> load_history(actor.id)
    end
  end

  defp load_history(socket, id) do
    definition_history = history_value(Jidoka.actor_definition_history(id))
    event_history = history_value(Jidoka.actor_event_history(id))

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

  defp reload_selected_actor(socket, id) do
    socket
    |> load_actors()
    |> select_actor(id, socket.assigns.panel)
  end

  defp refresh_selected_actor(%{assigns: %{selected_id: "new"}} = socket), do: socket

  defp refresh_selected_actor(socket) do
    case actor_for(socket.assigns.actors, socket.assigns.selected_id) do
      nil -> select_actor(socket, nil, socket.assigns.panel)
      actor -> assign(socket, :selected_actor, actor)
    end
  end

  defp actor_for(actors, id) when is_binary(id), do: Enum.find(actors, &(&1.id == id))
  defp actor_for(_actors, _id), do: nil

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

  defp revision_form(nil), do: revision_form("{}", "preserve")

  defp revision_form(actor) when is_map(actor) do
    revision_form(encode_json(actor.stored.document), "preserve")
  end

  defp revision_form(json, policy) do
    to_form(%{"json" => json, "state_policy" => policy}, as: :revision)
  end

  defp activation_form(nil), do: to_form(%{"activation" => "lazy"}, as: :intent)

  defp activation_form(actor) do
    to_form(%{"activation" => Atom.to_string(actor.stored.activation)}, as: :intent)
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
  defp activation(_value), do: {:error, :invalid_actor_activation}

  defp state_policy("preserve"), do: {:ok, :preserve}
  defp state_policy("reset"), do: {:ok, :reset}
  defp state_policy(_value), do: {:error, :invalid_actor_state_policy}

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

  defp result_text(%{output: output}) when is_binary(output), do: output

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
  defp error_message(reason), do: "Actor command failed: #{inspect(reason)}"

  defp partial_success_message(id, reason) do
    "Actor #{id} was created and enabled, but Runtime could not materialize it: #{error_message(reason)}"
  end

  defp lifecycle_success_message(id, :hibernate), do: "Actor #{id} is hibernated."
  defp lifecycle_success_message(id, :thaw), do: "Actor #{id} is running."

  defp lifecycle_error_message(:hibernate, reason),
    do: "Actor Hibernate failed: #{error_message(reason)}"

  defp lifecycle_error_message(:thaw, reason),
    do: "Actor Thaw failed: #{error_message(reason)}"

  defp enable_available?(%{stored: %{enabled: false, definition_status: :ready}}), do: true
  defp enable_available?(_actor), do: false

  defp disable_available?(%{stored: %{enabled: true}}), do: true
  defp disable_available?(_actor), do: false

  defp definition_commands_available?(%{
         stored: %{enabled: false, definition_status: :ready}
       }),
       do: true

  defp definition_commands_available?(_actor), do: false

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

  defp target_id(operation),
    do: operation["action_id"] || operation["target_id"] || "unbound"

  defp target_name(operation, actions) do
    case action_for(operation, actions) do
      %{"name" => name} -> name
      _other -> operation["name"] || target_id(operation)
    end
  end

  defp action_for(operation, actions) do
    Enum.find(actions, &(&1["id"] == target_id(operation)))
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
  defp event_history_dom_id(entry), do: "actor-event-#{entry.stream_version}"
  defp actor_dom_id(actor), do: "actor-#{actor.id}"

  defp event_label("actor.created"), do: "Created"
  defp event_label("actor.revised"), do: "Definition revised"
  defp event_label("actor.enabled"), do: "Enabled"
  defp event_label("actor.disabled"), do: "Disabled"
  defp event_label("actor.archived"), do: "Archived"
  defp event_label("actor.activation_changed"), do: "Activation changed"
  defp event_label("actor.definition_prepared"), do: "Definition prepared"
  defp event_label(event_type), do: event_type

  defp event_time(%DateTime{} = value), do: Calendar.strftime(value, "%Y-%m-%d %H:%M:%S UTC")
  defp event_time(value), do: to_string(value)

  defp actor_path("new", _panel), do: ~p"/actors/new"
  defp actor_path(id, "stored"), do: ~p"/actors/#{id}"
  defp actor_path(id, panel), do: ~p"/actors/#{id}/#{panel}"
end
