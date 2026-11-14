defmodule Jidoka.Capabilities.Actions do
  @moduledoc "Action discovery, input normalization, and local test execution."

  alias Jidoka.Capabilities.{Catalog, Library}

  @test_supervisor Jidoka.Capabilities.ActionTestSupervisor
  @test_config Application.compile_env(:jidoka, __MODULE__, [])
  @test_timeout_ms Keyword.fetch!(@test_config, :test_timeout_ms)
  @test_max_concurrency Keyword.fetch!(@test_config, :test_max_concurrency)
  @empty_requirements %{"reads" => %{}, "writes" => %{}, "write_refinements" => %{}}

  @type action_reference ::
          String.t()
          | {String.t(), pos_integer()}
          | %{required(:id) => String.t(), required(:vsn) => pos_integer()}
          | %{required(String.t()) => term()}

  @doc false
  def test_supervisor_child_spec do
    {Task.Supervisor, name: @test_supervisor, max_children: @test_max_concurrency}
  end

  @spec entries() :: [map()]
  def entries do
    Catalog.entries()
    |> Enum.flat_map(fn
      {{id, vsn}, {:action, module}} -> [describe_entry(id, vsn, module)]
      {_reference, _entry} -> []
    end)
    |> Enum.sort_by(&{&1["id"], &1["vsn"]})
  end

  @spec describe(action_reference()) :: {:ok, map()} | {:error, {:unknown_action, term()}}
  def describe(reference) do
    with {:ok, capability} <- action(reference) do
      {:ok, describe_entry(capability.id, capability.vsn, capability.target)}
    end
  end

  @spec fetch(action_reference()) :: {:ok, module()} | {:error, {:unknown_action, term()}}
  def fetch(reference) do
    with {:ok, capability} <- action(reference), do: {:ok, capability.target}
  end

  @spec state_requirements(action_reference()) ::
          {:ok, map()} | {:error, {:unknown_action, term()}}
  def state_requirements(reference) do
    with {:ok, module} <- fetch(reference), do: {:ok, requirements(module)}
  end

  @spec normalize_defaults(action_reference(), term()) :: {:ok, map()} | {:error, term()}
  def normalize_defaults(reference, defaults) do
    with {:ok, module} <- fetch(reference), do: normalize_values(module, defaults, :defaults)
  end

  @spec normalize_input(action_reference(), term(), term()) :: {:ok, map()} | {:error, term()}
  def normalize_input(reference, input, defaults) do
    with {:ok, module} <- fetch(reference), do: normalize_input_for(module, input, defaults)
  end

  @spec test_run(action_reference(), term(), term(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def test_run(reference, input, state, opts \\ [])

  def test_run(reference, input, state, opts)
      when is_map(input) and not is_struct(input) and is_map(state) and not is_struct(state) and
             is_list(opts) do
    with {:ok, capability} <- action(reference),
         true <- workbench_testable?(capability.target),
         {:ok, timeout} <- test_timeout(opts),
         {:ok, normalized_input} <- normalize_input_for(capability.target, input, %{}),
         {:ok, result} <- run_test(capability.target, normalized_input, state, timeout),
         {:ok, projection} <- test_projection(result, state) do
      {:ok,
       Map.merge(
         %{
           action_id: capability.id,
           action_version: capability.vsn,
           state_before: state
         },
         projection
       )}
    else
      false -> {:error, :action_not_workbench_testable}
      {:error, _reason} = error -> error
    end
  rescue
    error -> {:error, {:action_test_failed, Exception.message(error)}}
  end

  def test_run(_reference, _input, _state, _opts), do: {:error, :invalid_action_test_input}

  @doc false
  @spec validate_workbench_target(module()) :: :ok | {:error, term()}
  def validate_workbench_target(module) do
    if declares_workbench_testable?(module) do
      with {:ok, _requirements} <- declared_requirements(module), do: :ok
    else
      :ok
    end
  end

  defp describe_entry(id, vsn, module) do
    module.authoring_contract()
    |> Map.put("id", id)
    |> Map.put("vsn", vsn)
    |> Map.put("state_requirements", requirements(module))
    |> Map.put("workbench_testable", workbench_testable?(module))
  end

  defp requirements(module) do
    case declared_requirements(module) do
      {:ok, requirements} -> requirements
      {:error, _reason} -> @empty_requirements
    end
  end

  defp action(reference) do
    case Library.resolve(reference) do
      {:ok, %{kind: :action} = capability} -> {:ok, capability}
      _other -> {:error, {:unknown_action, reference}}
    end
  end

  defp normalize_input_for(module, input, defaults) do
    with {:ok, defaults} <- normalize_values(module, defaults, :defaults),
         {:ok, input} <- normalize_values(module, input, :input) do
      module.validate_params(Map.merge(defaults, input))
    end
  end

  defp workbench_testable?(module) do
    declares_workbench_testable?(module) and
      match?({:ok, _requirements}, declared_requirements(module))
  end

  defp declares_workbench_testable?(module) do
    function_exported?(module, :workbench_testable?, 0) and module.workbench_testable?() == true
  rescue
    _error -> false
  end

  defp declared_requirements(module) do
    with true <- function_exported?(module, :state_requirements, 0),
         %{"reads" => reads, "writes" => writes, "write_refinements" => refinements} =
           requirements <-
           module.state_requirements(),
         true <- map_size(requirements) == 3,
         true <- is_map(reads) and is_map(writes) and is_map(refinements) do
      {:ok, requirements}
    else
      _other -> {:error, :invalid_action_state_requirements}
    end
  rescue
    error -> {:error, {:invalid_action_state_requirements, Exception.message(error)}}
  end

  defp test_timeout(opts) do
    if Keyword.keyword?(opts) and Keyword.keys(opts) -- [:timeout] == [] do
      case Keyword.get(opts, :timeout, @test_timeout_ms) do
        timeout when is_integer(timeout) and timeout > 0 and timeout <= @test_timeout_ms ->
          {:ok, timeout}

        _timeout ->
          {:error, :invalid_action_test_timeout}
      end
    else
      {:error, :invalid_action_test_options}
    end
  end

  defp run_test(module, input, state, timeout) do
    task =
      Task.Supervisor.async_nolink(@test_supervisor, fn ->
        Jido.Exec.run(module, input, %{agent_state: %{data: state}}, timeout: timeout)
      end)

    result =
      case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
        {:ok, result} -> result
        {:exit, reason} -> {:error, {:action_test_failed, reason}}
        nil -> {:error, Jido.Error.timeout_error("Action test timed out", %{timeout: timeout})}
      end

    case result do
      {:ok, result} -> {:ok, result}
      {:ok, _result, effects} -> {:error, {:action_test_effects_not_supported, length(effects)}}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_action_test_result}
    end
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
