defmodule Jidoka.AgentDefinition do
  @moduledoc false

  alias Jido.Agent
  alias Jido.Agent.Authoring
  alias Jido.Codec.Data
  alias Jidoka.Capabilities

  @top_fields ~w(id agent_type_id name description schema_id initial_state metadata routes)
  @route_fields ~w(signal_type action_id defaults priority)

  @enforce_keys [
    :id,
    :agent_type_id,
    :schema_id,
    :initial_state,
    :metadata,
    :routes,
    :definition
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{}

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
         {:ok, routes, route_documents} <- routes(attrs["routes"], schema_id),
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
             route_documents
           ),
         {:ok, instance} <- Agent.instantiate(definition, id: id, state: initial_state) do
      {:ok,
       %__MODULE__{
         id: id,
         agent_type_id: agent_type_id,
         schema_id: schema_id,
         initial_state: instance.state,
         metadata: metadata,
         routes: route_documents,
         definition: definition
       }}
    end
  end

  def new(attrs), do: invalid("Agent definition must be an object", %{value: attrs})

  @doc false
  def normalize_action_input(action_id, input, defaults \\ %{}) do
    with {:ok, action} <- Capabilities.fetch(:action, action_id),
         {:ok, input} <- normalize_known_values(input, action.input_keys, :input),
         {:ok, defaults} <- normalize_known_values(defaults, action.input_keys, :defaults),
         do: action.value.validate_params(Map.merge(defaults, input))
  end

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
         route_documents
       ) do
    capability_metadata = %{
      "agent_type_id" => agent_type_id,
      "schema_id" => schema_id,
      "routes" => route_documents
    }

    with {:ok, definition} <-
           Agent.new(%{
             module: agent_type.value,
             name: "agent_" <> String.replace(id, "-", "_"),
             description:
               if(description == "", do: "Data-defined Agent #{name}", else: description),
             schema: schema.value,
             metadata: Map.put(metadata, "jidoka.capabilities", capability_metadata),
             routes: routes
           }),
         registry = Capabilities.registry(),
         {:ok, document} <- Agent.Codec.encode(definition, registry),
         do: Agent.Codec.decode(document, registry)
  end

  defp routes(routes, schema_id) when is_list(routes) and routes != [] do
    with {:ok, parsed} <- Authoring.traverse(routes, &route(&1, schema_id)),
         paths = Enum.map(parsed, &elem(&1, 0)),
         true <- length(paths) == length(Enum.uniq(paths)) do
      {:ok, Enum.map(parsed, &elem(&1, 1)), Enum.map(parsed, &elem(&1, 2))}
    else
      false -> invalid("Agent routes must use unique signal types")
      {:error, _reason} = error -> error
    end
  end

  defp routes(_routes, _schema_id), do: invalid("Agent routes must be a nonempty list")

  defp route(route, schema_id) when is_map(route) and not is_struct(route) do
    with {:ok, route} <- normalize_object(route, @route_fields),
         {:ok, signal_type} <- required_string(route["signal_type"], :signal_type),
         {:ok, action_id} <- required_string(route["action_id"], :action_id),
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
        "signal_type" => signal_type,
        "action_id" => action_id,
        "defaults" => public_values(defaults, action.input_keys),
        "priority" => priority
      }

      {:ok, {signal_type, route_spec, document}}
    end
  end

  defp route(_route, _schema_id), do: invalid("Each Agent route must be an object")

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
