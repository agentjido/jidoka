defmodule Jidoka.Actors.Lowerer do
  @moduledoc """
  Lowers one product Actor document into trusted Jido runtime data.

  The product document contains plain JSON data, one inline state schema, and
  stable Action IDs. Jidoka resolves the IDs and builds the runtime values.
  Jido does not read or store this product format.

  Jidoka keeps user state below the fixed `:data` runtime key. This keeps
  arbitrary JSON field names out of Jido's Plugin-owned top-level state.
  """

  alias Jido.Agent
  alias Jido.Agent.Authoring
  alias Jidoka.Actors.{DerivedActor, StoredActor}
  alias Jidoka.Library

  @schema_dialect "https://json-schema.org/draft/2020-12/schema"
  @top_fields ~w(type version id name description schema initial_state metadata routes)
  @route_fields ~w(signal_type action_id defaults priority)
  @schema_types ~w(string integer number boolean null array object)
  @schema_common_fields ~w($schema $id $comment title description type examples deprecated readOnly writeOnly)
  @schema_fields_by_type %{
    "string" => ~w(minLength maxLength pattern format),
    "integer" => ~w(minimum maximum exclusiveMinimum exclusiveMaximum multipleOf),
    "number" => ~w(minimum maximum exclusiveMinimum exclusiveMaximum multipleOf),
    "boolean" => [],
    "null" => [],
    "array" => ~w(items minItems maxItems uniqueItems),
    "object" => ~w(properties required additionalProperties)
  }
  @schema_string_formats ~w(email uri uuid)

  @doc "Validates and lowers one document or stored Actor."
  @spec lower(map() | StoredActor.t(), keyword()) ::
          {:ok, DerivedActor.t()} | {:error, term()}
  def lower(value, opts \\ [])

  def lower(%StoredActor{} = actor, []) do
    lower_document(StoredActor.document(actor), actor.enabled, actor.activation)
  end

  def lower(%StoredActor{}, _opts),
    do: invalid("Stored Actor derivation does not accept options")

  def lower(attrs, opts) when is_map(attrs) and not is_struct(attrs) and is_list(opts) do
    with {:ok, activation} <- activation_option(opts) do
      lower_document(attrs, false, activation)
    end
  end

  def lower(value, _opts), do: invalid("Actor document must be a JSON object", %{value: value})

  defp lower_document(attrs, enabled, activation) do
    with :ok <- json_value(attrs, []),
         {:ok, attrs} <- object(attrs, @top_fields, "Actor document"),
         :ok <- header(attrs),
         {:ok, id} <- identity(attrs["id"]),
         {:ok, name} <- optional_string(attrs, "name", :name, id, 200),
         {:ok, description} <- optional_string(attrs, "description", :description, "", 500),
         {:ok, schema_document, data_schema} <- lower_state_schema(attrs["schema"]),
         {:ok, metadata} <- metadata(Map.get(attrs, "metadata", %{})),
         {:ok, routes, route_documents} <- routes(attrs["routes"]),
         {:ok, operations} <- operations(route_documents),
         :ok <- state_compatible_operations(schema_document, operations),
         {:ok, jido_definition} <-
           Agent.new(%{
             module: Agent,
             name: internal_name(id),
             description: description,
             schema: Zoi.object(%{data: data_schema}),
             metadata: metadata,
             routes: routes
           }),
         {:ok, instance} <-
           Agent.instantiate(jido_definition,
             id: id,
             state: %{data: Map.get(attrs, "initial_state", %{})}
           ),
         initial_data = instance.state.data do
      document = %{
        "type" => "jidoka.actor",
        "version" => 1,
        "id" => id,
        "name" => name,
        "description" => description,
        "schema" => schema_document,
        "initial_state" => initial_data,
        "metadata" => metadata,
        "routes" => route_documents
      }

      contract = %{
        "type" => "jidoka.actor.contract",
        "version" => 1,
        "id" => id,
        "schema" => schema_document,
        "operations" => operations
      }

      derived =
        %DerivedActor{
          id: id,
          document: document,
          contract: contract,
          jido_definition: jido_definition,
          initial_state: instance.state,
          enabled: enabled,
          activation: activation,
          invariant_hash:
            invariant_hash(
              id,
              document,
              contract,
              jido_definition,
              instance.state,
              enabled,
              activation
            )
        }

      with :ok <- DerivedActor.validate(derived), do: {:ok, derived}
    end
  rescue
    error in [ArgumentError, FunctionClauseError, KeyError] ->
      invalid("Actor schema is invalid", %{reason: Exception.message(error)})
  end

  defp header(%{"type" => "jidoka.actor", "version" => 1}), do: :ok
  defp header(_attrs), do: invalid("Unknown Jidoka Actor document type or version")

  defp routes([_ | _] = routes) do
    with {:ok, parsed} <- Authoring.traverse(routes, &route/1),
         paths = Enum.map(parsed, &elem(&1, 0)),
         true <- length(paths) == length(Enum.uniq(paths)) do
      {:ok, Enum.map(parsed, &elem(&1, 1)), Enum.map(parsed, &elem(&1, 2))}
    else
      false -> invalid("Actor routes must use unique signal types")
      {:error, _reason} = error -> error
    end
  end

  defp routes(_routes), do: invalid("Actor routes must be a nonempty list")

  defp route(route) when is_map(route) and not is_struct(route) do
    defaults = Map.get(route, "defaults", %{})

    with {:ok, route} <- object(route, @route_fields, "Actor route"),
         {:ok, signal_type} <- required_string(route["signal_type"], :signal_type),
         {:ok, action_id} <- required_string(route["action_id"], :action_id),
         {:ok, action_module} <- Library.fetch(action_id),
         {:ok, normalized_defaults} <- Library.normalize_defaults(action_id, defaults),
         {:ok, priority} <- priority(route),
         {:ok, route_spec} <-
           Authoring.route(
             signal_type,
             if(normalized_defaults == %{},
               do: action_module,
               else: {action_module, normalized_defaults}
             ),
             priority: priority
           ) do
      document = %{
        "signal_type" => signal_type,
        "action_id" => action_id,
        "defaults" => defaults,
        "priority" => priority
      }

      {:ok, {signal_type, route_spec, document}}
    end
  end

  defp route(_route), do: invalid("Each Actor route must be an object")

  defp operations(routes), do: Authoring.traverse(routes, &operation/1)

  defp operation(%{
         "signal_type" => signal_type,
         "action_id" => action_id,
         "defaults" => defaults,
         "priority" => priority
       }) do
    with {:ok, description} <- Library.describe(action_id) do
      {:ok,
       %{
         "kind" => "action",
         "signal_type" => signal_type,
         "action_id" => action_id,
         "name" => description["name"],
         "description" => description["description"],
         "input_schema" => description["input_schema"],
         "output_schema" => description["output_schema"],
         "state_requirements" => description["state_requirements"],
         "defaults" => defaults,
         "priority" => priority
       }}
    end
  end

  defp operation(_route), do: invalid("Stored Actor route is invalid")

  defp activation_option(opts) do
    if Keyword.keyword?(opts) and Keyword.keys(opts) -- [:activation] == [] do
      case Keyword.get(opts, :activation, :lazy) do
        activation when activation in [:eager, :lazy] -> {:ok, activation}
        _value -> invalid("Actor activation must be eager or lazy")
      end
    else
      invalid("Actor derivation options are invalid")
    end
  end

  defp object(value, allowed, label) do
    unknown = Map.keys(value) -- allowed

    if unknown == [],
      do: {:ok, value},
      else: invalid("#{label} contains unknown fields", %{fields: unknown})
  end

  defp identity(id) do
    with {:ok, id} <- required_string(id, :id),
         true <- byte_size(id) <= 64,
         true <- Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id) do
      {:ok, id}
    else
      false ->
        invalid("Actor ID must start with a lowercase letter and use letters, numbers, - or _")

      {:error, _reason} = error ->
        error
    end
  end

  defp required_string(value, _field) when is_binary(value) do
    value = String.trim(value)
    if value == "", do: invalid("Required string is empty"), else: {:ok, value}
  end

  defp required_string(_value, field), do: invalid("#{field} is required")

  defp optional_string(object, key, field, default, limit) do
    case Map.fetch(object, key) do
      :error -> {:ok, default}
      {:ok, value} -> optional_string(value, field, limit)
    end
  end

  defp optional_string(value, field, limit) when is_binary(value) do
    value = String.trim(value)

    if byte_size(value) <= limit,
      do: {:ok, value},
      else: invalid("#{field} is too long")
  end

  defp optional_string(_value, field, _limit),
    do: invalid("#{field} must be a string")

  defp metadata(value) when is_map(value) and not is_struct(value), do: {:ok, value}
  defp metadata(_value), do: invalid("Actor metadata must be an object")

  defp priority(route) do
    case Map.fetch(route, "priority") do
      :error -> {:ok, 0}
      {:ok, value} when is_integer(value) -> {:ok, value}
      {:ok, _value} -> invalid("Route priority must be an integer")
    end
  end

  defp lower_state_schema(%{"type" => "object"} = document) do
    document = Map.put_new(document, "additionalProperties", false)

    with :ok <- validate_schema_node(document, []),
         schema <- Zoi.from_json_schema(document) do
      {:ok, document, schema}
    end
  end

  defp lower_state_schema(_document),
    do: invalid("Actor schema must be an inline JSON Schema object")

  defp validate_schema_node(node, path) when is_map(node) and not is_struct(node) do
    with {:ok, types} <- schema_types(node["type"], path),
         :ok <- allowed_schema_fields(node, types, path),
         :ok <- schema_annotations(node, path),
         :ok <- schema_object_fields(node, types, path),
         :ok <- schema_array_fields(node, types, path),
         :ok <- schema_string_fields(node, types, path),
         :ok <- schema_numeric_fields(node, types, path) do
      :ok
    end
  end

  defp validate_schema_node(_node, path),
    do: invalid("Each JSON Schema node must be an object", %{path: path})

  defp schema_types(type, _path) when type in @schema_types, do: {:ok, [type]}

  defp schema_types([_ | _] = types, path) do
    if Enum.all?(types, &(&1 in @schema_types)) and length(types) == length(Enum.uniq(types)),
      do: {:ok, types},
      else: invalid("JSON Schema has an unsupported type", %{path: path})
  end

  defp schema_types(_type, path),
    do: invalid("Each JSON Schema node must declare a supported type", %{path: path})

  defp allowed_schema_fields(node, types, path) do
    allowed =
      @schema_common_fields ++ Enum.flat_map(types, &Map.fetch!(@schema_fields_by_type, &1))

    unknown = Map.keys(node) -- allowed

    if unknown == [],
      do: :ok,
      else: invalid("JSON Schema contains unsupported keywords", %{path: path, fields: unknown})
  end

  defp schema_annotations(node, path) do
    with :ok <- schema_dialect(node, path),
         :ok <- optional_binary(node, "$id", path),
         :ok <- optional_binary(node, "$comment", path),
         :ok <- optional_binary(node, "title", path),
         :ok <- optional_binary(node, "description", path),
         :ok <- optional_list(node, "examples", path),
         :ok <- optional_boolean(node, "deprecated", path),
         :ok <- optional_boolean(node, "readOnly", path),
         :ok <- optional_boolean(node, "writeOnly", path) do
      :ok
    end
  end

  defp schema_dialect(node, path) do
    case Map.fetch(node, "$schema") do
      :error -> :ok
      {:ok, @schema_dialect} -> :ok
      {:ok, value} -> unsupported_schema_dialect(value, path)
    end
  end

  defp unsupported_schema_dialect(value, path) do
    invalid("JSON Schema dialect is not supported", %{
      path: path,
      received: value,
      supported: @schema_dialect
    })
  end

  defp schema_object_fields(node, types, path) do
    if "object" in types do
      properties = Map.get(node, "properties", %{})
      required = Map.get(node, "required", [])

      with true <- is_map(properties) and not is_struct(properties),
           true <-
             Enum.all?(properties, fn {key, value} -> is_binary(key) and is_map(value) end),
           true <- is_list(required) and Enum.all?(required, &is_binary/1),
           true <- length(required) == length(Enum.uniq(required)),
           true <- Enum.all?(required, &Map.has_key?(properties, &1)),
           :ok <- optional_boolean(node, "additionalProperties", path),
           :ok <- validate_schema_children(properties, path ++ ["properties"]) do
        :ok
      else
        false -> invalid("JSON Schema object fields are invalid", %{path: path})
        {:error, _reason} = error -> error
      end
    else
      :ok
    end
  end

  defp schema_array_fields(node, types, path) do
    if "array" in types do
      with :ok <- optional_schema(node, "items", path ++ ["items"]),
           :ok <- optional_nonnegative_integer(node, "minItems", path),
           :ok <- optional_nonnegative_integer(node, "maxItems", path),
           :ok <- optional_boolean(node, "uniqueItems", path) do
        :ok
      end
    else
      :ok
    end
  end

  defp schema_string_fields(node, types, path) do
    if "string" in types do
      with :ok <- optional_nonnegative_integer(node, "minLength", path),
           :ok <- optional_nonnegative_integer(node, "maxLength", path),
           :ok <- schema_pattern(node, path),
           :ok <- schema_format(node, path) do
        :ok
      end
    else
      :ok
    end
  end

  defp schema_numeric_fields(node, types, path) do
    if Enum.any?(types, &(&1 in ["integer", "number"])) do
      with :ok <- optional_number(node, "minimum", path),
           :ok <- optional_number(node, "maximum", path),
           :ok <- optional_number(node, "exclusiveMinimum", path),
           :ok <- optional_number(node, "exclusiveMaximum", path),
           :ok <- positive_number(node, "multipleOf", path) do
        :ok
      end
    else
      :ok
    end
  end

  defp validate_schema_children(properties, path) do
    Enum.reduce_while(properties, :ok, fn {key, child}, :ok ->
      case validate_schema_node(child, path ++ [key]) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp optional_schema(node, key, path) do
    case Map.fetch(node, key) do
      :error -> :ok
      {:ok, schema} -> validate_schema_node(schema, path)
    end
  end

  defp schema_pattern(node, path) do
    case Map.fetch(node, "pattern") do
      :error -> :ok
      {:ok, value} -> schema_pattern_value(value, path)
    end
  end

  defp schema_pattern_value(value, path) when is_binary(value) do
    case Regex.compile(value) do
      {:ok, _regex} -> :ok
      {:error, _reason} -> invalid("JSON Schema has an invalid pattern", %{path: path})
    end
  end

  defp schema_pattern_value(_value, path),
    do: invalid("JSON Schema pattern must be a string", %{path: path})

  defp schema_format(node, path) do
    case Map.fetch(node, "format") do
      :error -> :ok
      {:ok, value} when value in @schema_string_formats -> :ok
      {:ok, _value} -> invalid("JSON Schema has an unsupported string format", %{path: path})
    end
  end

  defp optional_binary(node, field, path),
    do: optional_value(node, field, path, &is_binary/1, "string")

  defp optional_list(node, field, path),
    do: optional_value(node, field, path, &is_list/1, "list")

  defp optional_boolean(node, field, path),
    do: optional_value(node, field, path, &is_boolean/1, "boolean")

  defp optional_nonnegative_integer(node, field, path),
    do: optional_value(node, field, path, &(is_integer(&1) and &1 >= 0), "nonnegative integer")

  defp optional_number(node, field, path),
    do: optional_value(node, field, path, &is_number/1, "number")

  defp positive_number(node, field, path),
    do: optional_value(node, field, path, &(is_number(&1) and &1 > 0), "positive number")

  defp optional_value(node, field, path, predicate, expected) do
    case Map.fetch(node, field) do
      :error ->
        :ok

      {:ok, value} ->
        if predicate.(value),
          do: :ok,
          else: invalid("JSON Schema #{field} must be a #{expected}", %{path: path})
    end
  end

  defp state_compatible_operations(schema, operations) do
    Enum.reduce_while(operations, :ok, fn operation, :ok ->
      case state_compatible_operation(schema, operation) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp state_compatible_operation(schema, %{
         "action_id" => action_id,
         "state_requirements" => requirements
       }) do
    with :ok <- readable_state(schema, action_id, requirements["reads"]),
         :ok <-
           writable_state(
             schema,
             action_id,
             requirements["writes"],
             requirements["write_refinements"] || %{}
           ) do
      :ok
    end
  end

  defp readable_state(schema, action_id, requirements) do
    properties = Map.get(schema, "properties", %{})
    required = Map.get(schema, "required", [])

    requirements
    |> Enum.sort()
    |> Enum.reduce_while(:ok, fn {field, accepted_types}, :ok ->
      result =
        with {:ok, field_schema} <- Map.fetch(properties, field),
             true <- field in required,
             {:ok, field_types} <- schema_types(field_schema["type"], ["properties", field]),
             true <- Enum.all?(field_types, &type_accepted?(&1, accepted_types)) do
          :ok
        else
          _other -> incompatible_state(action_id, field, "read", accepted_types)
        end

      case result do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp writable_state(schema, action_id, requirements, write_refinements) do
    properties = Map.get(schema, "properties", %{})
    additional? = Map.get(schema, "additionalProperties", false)

    requirements
    |> Enum.sort()
    |> Enum.reduce_while(:ok, fn {field, written_types}, :ok ->
      result =
        case Map.fetch(properties, field) do
          {:ok, field_schema} ->
            with :ok <-
                   writable_schema(
                     field_schema,
                     action_id,
                     field,
                     Map.get(write_refinements, field, [])
                   ),
                 {:ok, field_types} <-
                   schema_types(field_schema["type"], ["properties", field]),
                 true <- Enum.all?(written_types, &type_accepted?(&1, field_types)) do
              :ok
            else
              {:error, _reason} = error -> error
              _other -> incompatible_state(action_id, field, "write", written_types)
            end

          :error when additional? ->
            :ok

          :error ->
            incompatible_state(action_id, field, "write", written_types)
        end

      case result do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp type_accepted?("integer", accepted_types),
    do: "integer" in accepted_types or "number" in accepted_types

  defp type_accepted?(type, accepted_types), do: type in accepted_types

  defp writable_schema(field_schema, action_id, field, preserved_refinements) do
    refinements = Map.keys(field_schema) -- @schema_common_fields
    unsupported = refinements -- preserved_refinements

    if unsupported == [],
      do: :ok,
      else:
        invalid("Action writes cannot prove Actor schema refinements", %{
          action_id: action_id,
          field: field,
          refinements: Enum.sort(unsupported)
        })
  end

  defp incompatible_state(action_id, field, access, types) do
    invalid("Action state requirements do not match the Actor schema", %{
      action_id: action_id,
      field: field,
      access: access,
      types: types
    })
  end

  defp json_value(value, _path)
       when is_nil(value) or is_boolean(value) or is_integer(value) or is_float(value),
       do: :ok

  defp json_value(value, path) when is_binary(value) do
    if String.valid?(value),
      do: :ok,
      else: invalid("Actor document contains invalid UTF-8", %{path: path})
  end

  defp json_value(value, path) when is_list(value) do
    value
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {item, index}, :ok ->
      case json_value(item, path ++ [index]) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp json_value(value, path) when is_map(value) and not is_struct(value) do
    Enum.reduce_while(value, :ok, fn
      {key, item}, :ok when is_binary(key) ->
        case json_value(key, path) do
          :ok ->
            case json_value(item, path ++ [key]) do
              :ok -> {:cont, :ok}
              {:error, _reason} = error -> {:halt, error}
            end

          {:error, _reason} = error ->
            {:halt, error}
        end

      {key, _item}, :ok ->
        {:halt, invalid("Actor document keys must be strings", %{path: path, key: key})}
    end)
  end

  defp json_value(_value, path),
    do: invalid("Actor document contains a non-JSON value", %{path: path})

  defp internal_name(id), do: "actor_" <> String.replace(id, "-", "_")

  defp invariant_hash(
         id,
         document,
         contract,
         jido_definition,
         initial_state,
         enabled,
         activation
       ) do
    :erlang.phash2({
      id,
      document,
      contract,
      jido_definition,
      initial_state,
      enabled,
      activation
    })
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
