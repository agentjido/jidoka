defmodule Jidoka.Runtime.AgentInput do
  @moduledoc """
  The trusted Agent contract accepted by the Runtime boundary.

  Product contexts must convert their stored or derived values to this small
  runtime-owned value before they request a lifecycle operation.
  """

  alias Jido.Agent

  @enforce_keys [:id, :jido_definition, :enabled, :activation, :invariant_hash]
  defstruct @enforce_keys

  @opaque t :: %__MODULE__{
            id: String.t(),
            jido_definition: Agent.definition(),
            enabled: boolean(),
            activation: :eager | :lazy,
            invariant_hash: non_neg_integer()
          }

  @spec new(String.t(), Agent.definition(), boolean(), :eager | :lazy) ::
          {:ok, t()} | {:error, {:invalid_derived_agent, atom()}}
  def new(id, %Agent{} = definition, enabled, activation) do
    input = %__MODULE__{
      id: id,
      jido_definition: definition,
      enabled: enabled,
      activation: activation,
      invariant_hash: invariant_hash(id, definition, enabled, activation)
    }

    with :ok <- validate(input), do: {:ok, input}
  end

  def new(_id, _definition, _enabled, _activation), do: invalid(:invalid_runtime_input)

  @spec validate(term()) :: :ok | {:error, {:invalid_derived_agent, atom()}}
  def validate(%__MODULE__{} = input) do
    with :ok <- validate_identity(input.id),
         :ok <- validate_intent(input.enabled, input.activation),
         :ok <- validate_definition(input.id, input.jido_definition),
         :ok <- validate_invariant(input) do
      :ok
    end
  end

  def validate(_input), do: invalid(:expected_derived_agent)

  defp validate_identity(id) when is_binary(id) and byte_size(id) <= 64 do
    if Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id),
      do: :ok,
      else: invalid(:invalid_agent_id)
  end

  defp validate_identity(_id), do: invalid(:invalid_agent_id)

  defp validate_intent(enabled, activation)
       when is_boolean(enabled) and activation in [:eager, :lazy],
       do: :ok

  defp validate_intent(_enabled, _activation), do: invalid(:invalid_runtime_intent)

  defp validate_definition(id, %Agent{id: nil, state: nil} = definition) do
    case Agent.instantiate(definition, id: id) do
      {:ok, %Agent{id: ^id}} -> :ok
      _other -> invalid(:invalid_jido_definition)
    end
  rescue
    _exception -> invalid(:invalid_jido_definition)
  end

  defp validate_definition(_id, _definition), do: invalid(:invalid_jido_definition)

  defp validate_invariant(%__MODULE__{} = input) do
    expected = invariant_hash(input.id, input.jido_definition, input.enabled, input.activation)
    if input.invariant_hash === expected, do: :ok, else: invalid(:invariant_mismatch)
  end

  defp invariant_hash(id, definition, enabled, activation),
    do: :erlang.phash2({id, definition, enabled, activation})

  defp invalid(reason), do: {:error, {:invalid_derived_agent, reason}}
end
