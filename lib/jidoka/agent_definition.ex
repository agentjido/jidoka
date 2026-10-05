defmodule Jidoka.AgentDefinition do
  @moduledoc """
  Compiles one external Jidoka authoring request into trusted Jido data.

  This module is an input boundary. It validates stable capability IDs and
  string-keyed values before it creates a neutral Jido Agent definition. It is
  not an Agent process, a stored domain record, or a public view.
  """

  alias Jido.Agent
  alias Jido.Agent.Authoring
  alias Jido.Codec.Data
  alias Jidoka.{Capabilities, CodecRegistry}

  @top_fields ~w(id agent_type_id name description schema_id initial_state metadata routes ai_profiles)
  @route_fields ~w(signal_type action_id ai_profile_id defaults priority)
  @profile_fields ~w(profile_id model_id instructions controls result_field tool_ids)
  @control_fields ~w(timeout max_iterations max_model_calls max_tool_calls)
  @control_keys %{
    "timeout" => :timeout,
    "max_iterations" => :max_iterations,
    "max_model_calls" => :max_model_calls,
    "max_tool_calls" => :max_tool_calls
  }

  @enforce_keys [:id, :document, :initial_state, :definition]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t(),
          document: map(),
          initial_state: map(),
          definition: Agent.definition()
        }

  @doc false
  @spec new(map()) :: {:ok, t()} | {:error, term()}
  def new(attrs) when is_map(attrs) and not is_struct(attrs) do
    with {:ok, attrs} <- normalize_object(attrs, @top_fields),
         {:ok, id} <- identity(attrs["id"]),
         agent_type_id = attrs["agent_type_id"] || Capabilities.core_agent_id(),
         {:ok, agent_type} <- Capabilities.fetch(:agent, agent_type_id),
         {:ok, schema_id} <- required_string(attrs["schema_id"], :schema_id),
         {:ok, schema} <- Capabilities.fetch(:schema, schema_id),
         {:ok, name} <- optional_string(attrs["name"], :name, id),
         {:ok, description} <- optional_string(attrs["description"], :description, ""),
         {:ok, metadata} <- metadata(attrs["metadata"] || %{}, name),
         {:ok, initial_state} <- state(attrs["initial_state"] || %{}, schema),
         {:ok, routes, ai_routes, route_documents} <- routes(attrs["routes"], schema_id),
         {:ok, profiles, profile_documents} <-
           ai_profiles(attrs["ai_profiles"] || [], schema, ai_routes),
         {:ok, definition} <-
           definition(
             id,
             agent_type,
             schema,
             name,
             description,
             metadata,
             routes,
             agent_type_id,
             schema_id,
             route_documents,
             profiles,
             profile_documents
           ),
         {:ok, instance} <- Agent.instantiate(definition, id: id, state: initial_state) do
      document = %{
        "id" => id,
        "agent_type_id" => agent_type_id,
        "name" => name,
        "description" => description,
        "schema_id" => schema_id,
        "initial_state" =>
          instance.state
          |> Map.take(Map.values(schema.state_keys))
          |> public_values(schema.state_keys),
        "metadata" => metadata,
        "routes" => Enum.map(route_documents, &Map.delete(&1, "kind")),
        "ai_profiles" => profile_documents
      }

      with :ok <- Data.check_document(document) do
        {:ok,
         %__MODULE__{
           id: id,
           document: document,
           initial_state: instance.state,
           definition: definition
         }}
      end
    end
  end

  def new(attrs), do: invalid("Agent definition must be an object", %{value: attrs})

  defp definition(
         id,
         agent_type,
         schema,
         name,
         description,
         metadata,
         routes,
         agent_type_id,
         schema_id,
         route_documents,
         profiles,
         profile_documents
       ) do
    capability_metadata = %{
      "agent_type_id" => agent_type_id,
      "schema_id" => schema_id,
      "routes" => route_documents,
      "ai_profiles" => profile_documents
    }

    with {:ok, base} <-
           Agent.new(%{
             module: agent_type.value,
             name: "agent_" <> String.replace(id, "-", "_"),
             description:
               if(description == "", do: "Data-defined Agent #{name}", else: description),
             schema: schema.value,
             metadata: Map.put(metadata, "jidoka.capabilities", capability_metadata),
             routes: routes
           }),
         {:ok, definition} <- lower_ai(base, profiles),
         registry = CodecRegistry.registry(),
         {:ok, document} <- Agent.Codec.encode(definition, registry),
         do: Agent.Codec.decode(document, registry)
  end

  defp routes(routes, schema_id) when is_list(routes) and routes != [] do
    with {:ok, parsed} <- Authoring.traverse(routes, &route(&1, schema_id)),
         paths = Enum.map(parsed, &elem(&1, 0)),
         true <- length(paths) == length(Enum.uniq(paths)) do
      action_routes =
        parsed
        |> Enum.filter(&(elem(&1, 1) == :action))
        |> Enum.map(&elem(&1, 3))

      ai_routes =
        parsed
        |> Enum.filter(&(elem(&1, 1) == :ai))
        |> Enum.group_by(&elem(&1, 2), &elem(&1, 0))

      {:ok, action_routes, ai_routes, Enum.map(parsed, &elem(&1, 4))}
    else
      false -> invalid("Agent routes must use unique signal types")
      {:error, _reason} = error -> error
    end
  end

  defp routes(_routes, _schema_id), do: invalid("Agent routes must be a nonempty list")

  defp route(route, schema_id) when is_map(route) and not is_struct(route) do
    with {:ok, route} <- normalize_object(route, @route_fields),
         {:ok, signal_type} <- required_string(route["signal_type"], :signal_type) do
      route_target(route, signal_type, schema_id)
    end
  end

  defp route(_route, _schema_id), do: invalid("Each Agent route must be an object")

  defp route_target(route, signal_type, schema_id) do
    case {route["action_id"], route["ai_profile_id"]} do
      {action_id, nil} when not is_nil(action_id) ->
        action_route(route, signal_type, schema_id, action_id)

      {nil, profile_id} when not is_nil(profile_id) ->
        ai_route(route, signal_type, profile_id)

      _other ->
        invalid("Each Agent route must select exactly one action_id or ai_profile_id")
    end
  end

  defp action_route(route, signal_type, schema_id, action_id) do
    with {:ok, action_id} <- required_string(action_id, :action_id),
         {:ok, action} <- Capabilities.fetch(:action, action_id),
         :ok <- compatible(action, schema_id),
         {:ok, defaults} <-
           normalize_known_values(route["defaults"] || %{}, action.input_keys, :defaults),
         {:ok, priority} <- priority(route["priority"]),
         {:ok, route_spec} <-
           Authoring.route(
             signal_type,
             if(defaults == %{}, do: action.value, else: {action.value, defaults}),
             priority: priority
           ) do
      document = %{
        "kind" => "action",
        "signal_type" => signal_type,
        "action_id" => action_id,
        "defaults" => public_values(defaults, action.input_keys),
        "priority" => priority
      }

      {:ok, {signal_type, :action, action_id, route_spec, document}}
    end
  end

  defp ai_route(route, signal_type, profile_id) do
    with {:ok, profile_id} <- required_string(profile_id, :ai_profile_id),
         {:ok, profile} <- Capabilities.fetch(:ai_profile, profile_id),
         :ok <- no_action_options(route) do
      document = %{
        "kind" => "ai",
        "signal_type" => signal_type,
        "ai_profile_id" => profile_id
      }

      {:ok, {signal_type, :ai, profile_id, profile.value, document}}
    end
  end

  defp no_action_options(route) do
    if is_nil(route["defaults"]) and is_nil(route["priority"]),
      do: :ok,
      else: invalid("AI routes do not accept Action defaults or priority")
  end

  defp ai_profiles([], _schema, ai_routes) when map_size(ai_routes) == 0,
    do: {:ok, [], []}

  defp ai_profiles([], _schema, _ai_routes),
    do: invalid("Each AI route must reference a declared AI profile")

  defp ai_profiles(profiles, schema, ai_routes) when is_list(profiles) do
    with {:ok, parsed} <- Authoring.traverse(profiles, &ai_profile(&1, schema, ai_routes)),
         ids = Enum.map(parsed, &elem(&1, 0)),
         true <- length(ids) == length(Enum.uniq(ids)),
         true <- MapSet.new(ids) == MapSet.new(Map.keys(ai_routes)) do
      {:ok, Enum.map(parsed, &elem(&1, 1)), Enum.map(parsed, &elem(&1, 2))}
    else
      false -> invalid("AI profiles and AI routes must reference the same profile IDs")
      {:error, _reason} = error -> error
    end
  end

  defp ai_profiles(_profiles, _schema, _ai_routes),
    do: invalid("ai_profiles must be a list")

  defp ai_profile(profile, schema, ai_routes)
       when is_map(profile) and not is_struct(profile) do
    with {:ok, profile} <- normalize_object(profile, @profile_fields),
         {:ok, profile_id} <- required_string(profile["profile_id"], :profile_id),
         {:ok, profile_capability} <- Capabilities.fetch(:ai_profile, profile_id),
         {:ok, model_id} <- required_string(profile["model_id"], :model_id),
         {:ok, model} <- Capabilities.fetch(:model, model_id),
         {:ok, instructions} <- instructions(profile["instructions"]),
         {:ok, controls} <- controls(profile["controls"] || %{}),
         {:ok, result_field} <- required_string(profile["result_field"], :result_field),
         {:ok, result_key} <- state_key(schema, result_field),
         :ok <- no_tools(profile["tool_ids"] || []),
         {:ok, paths} <- fetch_ai_routes(ai_routes, profile_id) do
      source = %{
        id: profile_capability.value,
        model: model.value,
        instructions: instructions,
        controls: controls,
        result: %{into: result_key},
        routes: paths
      }

      document = %{
        "profile_id" => profile_id,
        "model_id" => model_id,
        "instructions" => instructions,
        "controls" => public_controls(controls),
        "result_field" => result_field,
        "tool_ids" => []
      }

      {:ok, {profile_id, source, document}}
    end
  end

  defp ai_profile(_profile, _schema, _ai_routes),
    do: invalid("Each AI profile must be an object")

  defp controls(value) when is_map(value) and not is_struct(value) do
    with {:ok, value} <- normalize_object(value, @control_fields),
         {:ok, controls} <- normalize_known_values(value, @control_keys, :controls),
         :ok <- control_limits(controls) do
      {:ok, controls}
    end
  end

  defp controls(_value), do: invalid("AI profile controls must be an object")

  defp control_limits(controls) do
    valid? =
      Enum.all?(controls, fn
        {:timeout, value} -> is_integer(value) and value in 1..120_000
        {:max_iterations, value} -> is_integer(value) and value in 1..8
        {:max_model_calls, value} -> is_integer(value) and value in 1..12
        {:max_tool_calls, value} -> is_integer(value) and value in 1..16
      end)

    if valid?,
      do: :ok,
      else: invalid("AI profile controls exceed the Jidoka limits")
  end

  defp instructions(nil), do: {:ok, nil}

  defp instructions(value) when is_binary(value) do
    if byte_size(value) <= 10_000,
      do: {:ok, value},
      else: invalid("AI profile instructions are too long")
  end

  defp instructions(_value), do: invalid("AI profile instructions must be a string")

  defp state_key(schema, field) do
    case Map.fetch(schema.state_keys, field) do
      {:ok, key} -> {:ok, key}
      :error -> invalid("AI profile result_field is not in the selected schema", %{field: field})
    end
  end

  defp fetch_ai_routes(routes, profile_id) do
    case Map.fetch(routes, profile_id) do
      {:ok, [_ | _] = paths} -> {:ok, paths}
      _ -> invalid("AI profile must have at least one route", %{profile_id: profile_id})
    end
  end

  defp no_tools([]), do: :ok

  defp no_tools(_tool_ids),
    do: invalid("Data-defined AI tools are not supported yet")

  defp lower_ai(base, []), do: {:ok, base}
  defp lower_ai(base, profiles), do: Jido.AI.Authoring.lower(base, profiles)

  defp public_controls(controls) do
    reverse = Map.new(@control_keys, fn {public, trusted} -> {trusted, public} end)
    Map.new(controls, fn {key, value} -> {Map.fetch!(reverse, key), value} end)
  end

  defp compatible(%{schemas: schemas}, schema_id) do
    if schema_id in schemas,
      do: :ok,
      else: invalid("Action is not compatible with the selected schema", %{schema_id: schema_id})
  end

  defp state(value, schema) do
    normalize_known_values(value, schema.state_keys, :initial_state)
  end

  defp metadata(value, name) when is_map(value) and not is_struct(value) do
    with true <- Enum.all?(Map.keys(value), &is_binary/1),
         :ok <- Data.check_document(value) do
      {:ok, Map.put_new(value, "display_name", name)}
    else
      false -> invalid("Agent metadata keys must be strings")
      {:error, _reason} = error -> error
    end
  end

  defp metadata(_value, _name), do: invalid("Agent metadata must be an object")

  defp normalize_known_values(value, mapping, field)
       when is_map(value) and not is_struct(value) do
    Enum.reduce_while(value, {:ok, %{}}, fn {key, item}, {:ok, acc} ->
      public_key = if is_atom(key), do: Atom.to_string(key), else: key

      case Map.fetch(mapping, public_key) do
        {:ok, trusted_key} -> {:cont, {:ok, Map.put(acc, trusted_key, item)}}
        :error -> {:halt, invalid("Unknown #{field} field", %{field: public_key})}
      end
    end)
  end

  defp normalize_known_values(_value, _mapping, field),
    do: invalid("#{field} must be an object")

  defp normalize_object(value, allowed) do
    pairs =
      Enum.map(value, fn {key, item} ->
        normalized =
          if is_atom(key) and Atom.to_string(key) in allowed, do: Atom.to_string(key), else: key

        {normalized, item}
      end)

    object = Map.new(pairs)
    unknown = Map.keys(object) -- allowed

    cond do
      length(pairs) != map_size(object) -> invalid("Definition contains duplicate fields")
      unknown != [] -> invalid("Definition contains unknown fields", %{fields: unknown})
      true -> {:ok, object}
    end
  end

  defp identity(id) do
    with {:ok, id} <- required_string(id, :id),
         true <- byte_size(id) <= 64,
         true <- Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id) do
      {:ok, id}
    else
      false ->
        invalid("Agent ID must start with a lowercase letter and use letters, numbers, - or _")

      {:error, _reason} = error ->
        error
    end
  end

  defp required_string(value, field) when is_binary(value) do
    value = String.trim(value)
    if value == "", do: invalid("#{field} is required"), else: {:ok, value}
  end

  defp required_string(_value, field), do: invalid("#{field} is required")

  defp optional_string(nil, _field, default), do: {:ok, default}

  defp optional_string(value, field, _default) when is_binary(value) do
    value = String.trim(value)

    if byte_size(value) <= 200,
      do: {:ok, value},
      else: invalid("#{field} is too long")
  end

  defp optional_string(_value, field, _default), do: invalid("#{field} must be a string")

  defp priority(nil), do: {:ok, 0}
  defp priority(value) when is_integer(value), do: {:ok, value}
  defp priority(_value), do: invalid("Route priority must be an integer")

  defp public_values(values, mapping) do
    reverse = Map.new(mapping, fn {public, trusted} -> {trusted, public} end)
    Map.new(values, fn {key, value} -> {Map.fetch!(reverse, key), value} end)
  end

  defp invalid(message, details \\ %{}) do
    {:error,
     Jido.Error.validation_error(message,
       kind: :input,
       subject: __MODULE__,
       details: details
     )}
  end
end
