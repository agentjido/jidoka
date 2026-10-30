defmodule Jidoka.Capabilities.Actions do
  @moduledoc "Action discovery, input normalization, and local test execution."

  alias Jido.Authoring.Registry, as: AuthoringRegistry
  alias Jidoka.Capabilities.Catalog

  @spec entries() :: [map()]
  def entries do
    Catalog.registry().entries
    |> Enum.flat_map(fn
      {{id, vsn}, {:action, module}} -> [describe_entry(id, vsn, module)]
      {_reference, _entry} -> []
    end)
    |> Enum.sort_by(&{&1["id"], &1["vsn"]})
  end

  @spec describe(term()) :: {:ok, map()} | {:error, {:unknown_action, term()}}
  def describe(id) do
    with {:ok, module} <- fetch(id), do: {:ok, describe_entry(id, 1, module)}
  end

  @spec fetch(term()) :: {:ok, module()} | {:error, {:unknown_action, term()}}
  def fetch(id) do
    case AuthoringRegistry.resolve(Catalog.registry(), {id, 1}, :action) do
      {:ok, action} -> {:ok, action}
      {:error, _reason} -> {:error, {:unknown_action, id}}
    end
  end

  @spec state_requirements(term()) :: {:ok, map()} | {:error, {:unknown_action, term()}}
  def state_requirements(id) do
    with {:ok, module} <- fetch(id), do: {:ok, requirements(module)}
  end

  @spec normalize_defaults(term(), term()) :: {:ok, map()} | {:error, term()}
  def normalize_defaults(id, defaults) do
    with {:ok, module} <- fetch(id), do: normalize_values(module, defaults, :defaults)
  end

  @spec normalize_input(term(), term(), term()) :: {:ok, map()} | {:error, term()}
  def normalize_input(id, input, defaults) do
    with {:ok, module} <- fetch(id),
         {:ok, defaults} <- normalize_values(module, defaults, :defaults),
         {:ok, input} <- normalize_values(module, input, :input) do
      module.validate_params(Map.merge(defaults, input))
    end
  end

  @spec test_run(term(), term(), term()) :: {:ok, map()} | {:error, term()}
  def test_run(id, input, state)
      when is_map(input) and not is_struct(input) and is_map(state) and not is_struct(state) do
    with {:ok, module} <- fetch(id),
         {:ok, normalized_input} <- normalize_input(id, input, %{}),
         {:ok, result} <- Jido.Exec.run(module, normalized_input, %{agent_state: %{data: state}}),
         {:ok, projection} <- test_projection(result, state) do
      {:ok, Map.merge(%{action_id: id, state_before: state}, projection)}
    end
  rescue
    error -> {:error, {:action_test_failed, Exception.message(error)}}
  end

  def test_run(_id, _input, _state), do: {:error, :invalid_action_test_input}

  defp describe_entry(id, vsn, module) do
    module.authoring_contract()
    |> Map.put("id", id)
    |> Map.put("vsn", vsn)
    |> Map.put("state_requirements", requirements(module))
  end

  defp requirements(module) do
    if function_exported?(module, :state_requirements, 0),
      do: module.state_requirements(),
      else: %{}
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

  defp test_projection(%{data: data}, _state_before) when is_map(data),
    do: {:ok, %{state_after: data}}

  defp test_projection(result, state_before),
    do: {:ok, %{state_after: state_before, output: result}}
end
