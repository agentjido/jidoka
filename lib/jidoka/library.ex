defmodule Jidoka.Library do
  @moduledoc """
  The product-owned Action list for data-defined Agents.

  Each stable string ID selects one trusted module. The Action owns its input
  contract and execution. The Agent definition owns its state schema.
  """

  @actions %{
    "actions/greet/v1" => Jidoka.Actions.Greet,
    "actions/increment/v1" => Jidoka.Actions.Increment,
    "actions/reset-counter/v1" => Jidoka.Actions.ResetCounter
  }

  @doc "Returns JSON-safe descriptions of the Actions available to Agent authors."
  @spec entries() :: [map()]
  def entries do
    @actions
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {id, module} -> describe_entry(id, module) end)
  end

  @doc "Returns the public description for one stable Action ID."
  @spec describe(term()) :: {:ok, map()} | {:error, {:unknown_action, term()}}
  def describe(id) do
    with {:ok, module} <- lookup(id), do: {:ok, describe_entry(id, module)}
  end

  @doc "Resolves a stable Action ID to its trusted module."
  @spec fetch(term()) :: {:ok, module()} | {:error, {:unknown_action, term()}}
  def fetch(id) do
    lookup(id)
  end

  @doc "Returns the state fields that one registered Action reads and writes."
  @spec state_requirements(term()) :: {:ok, map()} | {:error, {:unknown_action, term()}}
  def state_requirements(id) do
    with {:ok, module} <- fetch(id), do: {:ok, module.state_requirements()}
  end

  @doc "Maps supplied JSON default keys to the Action schema's trusted keys."
  @spec normalize_defaults(term(), term()) :: {:ok, map()} | {:error, term()}
  def normalize_defaults(id, defaults) do
    with {:ok, module} <- fetch(id), do: normalize_values(module, defaults, :defaults)
  end

  @doc "Merges defaults and call input, then validates the complete Action input."
  @spec normalize_input(term(), term(), term()) :: {:ok, map()} | {:error, term()}
  def normalize_input(id, input, defaults) do
    with {:ok, module} <- fetch(id),
         {:ok, defaults} <- normalize_values(module, defaults, :defaults),
         {:ok, input} <- normalize_values(module, input, :input) do
      module.validate_params(Map.merge(defaults, input))
    end
  end

  defp lookup(id) do
    case Map.fetch(@actions, id) do
      {:ok, action} -> {:ok, action}
      :error -> {:error, {:unknown_action, id}}
    end
  end

  defp describe_entry(id, module) do
    module.to_json()
    |> Map.put("id", id)
    |> Map.put("state_requirements", module.state_requirements())
  end

  defp normalize_values(module, values, field)
       when is_map(values) and not is_struct(values) do
    mapping = input_keys(module)

    values
    |> Enum.reduce_while({:ok, %{}}, fn {key, value}, {:ok, normalized} ->
      public_key = if is_atom(key), do: Atom.to_string(key), else: key

      case Map.fetch(mapping, public_key) do
        {:ok, trusted_key} ->
          if Map.has_key?(normalized, trusted_key) do
            {:halt, {:error, {:duplicate_action_input, field, public_key}}}
          else
            {:cont, {:ok, Map.put(normalized, trusted_key, value)}}
          end

        :error ->
          {:halt, {:error, {:unknown_action_input, field, public_key}}}
      end
    end)
    |> then(fn
      {:ok, normalized} -> validate_supplied_values(module, normalized, field)
      {:error, _reason} = error -> error
    end)
  end

  defp normalize_values(_module, values, field),
    do: {:error, {:invalid_action_input, field, values}}

  defp validate_supplied_values(_module, values, _field) when map_size(values) == 0,
    do: {:ok, values}

  defp validate_supplied_values(module, values, field) do
    properties = input_fields(module)

    Enum.reduce_while(values, {:ok, values}, fn {key, value}, result ->
      property = Map.fetch!(properties, key)

      case Zoi.parse(property, value) do
        {:ok, _value} -> {:cont, result}
        {:error, reason} -> {:halt, {:error, {:invalid_action_input, field, key, reason}}}
      end
    end)
  rescue
    error -> {:error, {:invalid_action_input, field, Exception.message(error)}}
  end

  defp input_keys(module) do
    module
    |> input_fields()
    |> Map.keys()
    |> Map.new(fn key -> {to_string(key), key} end)
  end

  defp input_fields(module), do: schema_fields(module.schema())

  defp schema_fields([]), do: %{}

  defp schema_fields(%Zoi.Types.Map{fields: fields}), do: Map.new(fields)
end
