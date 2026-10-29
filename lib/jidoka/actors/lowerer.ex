defmodule Jidoka.Actors.Lowerer do
  @moduledoc """
  Lowers one version 1 Jidoka Actor document into trusted Jido runtime data.

  The product document contains one standard Jido Authoring Agent definition.
  Jidoka resolves all executable references through its trusted Registry.
  """

  alias Jido.Agent
  alias Jidoka.Actors.{DerivedActor, StoredActor}
  alias Jidoka.Capabilities

  @document_fields ~w(type version id name description initial_state definition)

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
         {:ok, attrs} <- object(attrs, @document_fields, "Actor document"),
         :ok <- header(attrs),
         {:ok, id} <- identity(attrs["id"]),
         {:ok, name} <- optional_string(attrs, "name", :name, id, 200),
         {:ok, description} <- optional_string(attrs, "description", :description, "", 500),
         {:ok, definition} <- Capabilities.decode_agent(attrs["definition"]),
         {:ok, canonical_definition} <- Capabilities.encode_agent(definition),
         true <- canonical_definition == attrs["definition"],
         {:ok, instance} <- Agent.instantiate(definition, id: id),
         {:ok, initial_state} <- json_safe(instance.state),
         true <- initial_state == attrs["initial_state"],
         {:ok, schema} <- Capabilities.json_schema(definition),
         {:ok, operations} <- traverse(definition.routes, &Capabilities.operation/1),
         true <- operations != [] do
      document = %{
        "type" => "jidoka.actor",
        "version" => 1,
        "id" => id,
        "name" => name,
        "description" => description,
        "initial_state" => initial_state,
        "definition" => canonical_definition
      }

      contract = %{
        "type" => "jidoka.actor.contract",
        "version" => 1,
        "id" => id,
        "schema" => schema,
        "operations" => operations
      }

      derived =
        %DerivedActor{
          id: id,
          document: document,
          contract: contract,
          jido_definition: definition,
          initial_state: instance.state,
          enabled: enabled,
          activation: activation,
          invariant_hash:
            invariant_hash(
              id,
              document,
              contract,
              definition,
              instance.state,
              enabled,
              activation
            )
        }

      with :ok <- DerivedActor.validate(derived), do: {:ok, derived}
    else
      false -> invalid("Actor document does not match its trusted Agent definition")
      {:error, _reason} = error -> error
    end
  rescue
    error in [ArgumentError, FunctionClauseError, KeyError] ->
      invalid("Agent definition is invalid", %{reason: Exception.message(error)})
  end

  defp header(%{"type" => "jidoka.actor", "version" => 1}), do: :ok
  defp header(_attrs), do: invalid("Unknown Jidoka Actor document type or version")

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

  defp traverse(values, fun) when is_list(values) do
    values
    |> Enum.reduce_while({:ok, []}, fn value, {:ok, results} ->
      case fun.(value) do
        {:ok, result} -> {:cont, {:ok, [result | results]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, results} -> {:ok, Enum.reverse(results)}
      {:error, _reason} = error -> error
    end
  end

  defp traverse(_values, _fun), do: invalid("Agent routes must be a list")

  defp json_safe(value) do
    with {:ok, json} <- Jason.encode(value), do: Jason.decode(json)
  end

  defp json_value(value, _path)
       when is_nil(value) or is_boolean(value) or is_integer(value) or is_float(value),
       do: :ok

  defp json_value(value, _path) when is_binary(value) do
    if String.valid?(value), do: :ok, else: invalid("Actor document contains invalid UTF-8")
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
        case json_value(item, path ++ [key]) do
          :ok -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end

      {key, _item}, :ok ->
        {:halt, invalid("Actor document keys must be strings", %{path: path, key: key})}
    end)
  end

  defp json_value(_value, path),
    do: invalid("Actor document contains a non-JSON value", %{path: path})

  defp invariant_hash(id, document, contract, definition, initial_state, enabled, activation) do
    :erlang.phash2({
      id,
      document,
      contract,
      definition,
      initial_state,
      enabled,
      activation
    })
  end

  defp invalid(message, details \\ %{}) do
    {:error,
     Jido.Error.validation_error(message,
       subject: __MODULE__,
       details: details
     )}
  end
end
