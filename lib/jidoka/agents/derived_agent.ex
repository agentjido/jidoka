defmodule Jidoka.Agents.DerivedAgent do
  @moduledoc """
  Ephemeral Agent data that is ready for Store and Runtime boundaries.

  `Jidoka.Agents.Lowerer` is the normal constructor. This struct is an
  application trust boundary, not a security capability. Store and Runtime
  boundaries must call `validate/1` before they cause an effect.
  """

  alias Jido.Agent
  alias Jidoka.Capabilities
  alias Jidoka.Runtime.AgentInput

  @enforce_keys [
    :id,
    :document,
    :contract,
    :jido_definition,
    :initial_state,
    :enabled,
    :activation,
    :invariant_hash
  ]
  defstruct @enforce_keys

  @opaque t :: %__MODULE__{
            id: String.t(),
            document: map(),
            contract: map(),
            jido_definition: Agent.definition(),
            initial_state: map(),
            enabled: boolean(),
            activation: :eager | :lazy,
            invariant_hash: non_neg_integer()
          }

  @document_fields ~w(type version id name description initial_state definition)

  @doc "Returns the public operations from the derived contract."
  @spec operations(t()) :: [map()]
  def operations(%__MODULE__{contract: contract}), do: contract["operations"]

  @doc "Checks structural invariants without lowering the document again."
  @spec validate(term()) :: :ok | {:error, {:invalid_derived_agent, atom()}}
  def validate(%__MODULE__{} = agent) do
    with :ok <- validate_document(agent.document),
         :ok <- validate_identity(agent),
         :ok <- validate_intent(agent),
         :ok <- validate_public_contract(agent),
         :ok <- validate_initial_state(agent),
         :ok <- validate_jido_definition(agent),
         :ok <- validate_invariant_hash(agent) do
      :ok
    end
  end

  def validate(_value), do: invalid(:expected_derived_agent)

  @doc false
  @spec runtime_input(t()) :: {:ok, AgentInput.t()} | {:error, term()}
  def runtime_input(%__MODULE__{} = agent) do
    with :ok <- validate(agent) do
      AgentInput.new(agent.id, agent.jido_definition, agent.enabled, agent.activation)
    end
  end

  defp validate_document(document) when is_map(document) and not is_struct(document) do
    valid_shape? =
      Enum.sort(Map.keys(document)) == Enum.sort(@document_fields) and
        document["type"] == "jidoka.agent" and document["version"] == 1 and
        valid_id?(document["id"]) and is_binary(document["name"]) and
        is_binary(document["description"]) and plain_map?(document["initial_state"]) and
        plain_map?(document["definition"])

    cond do
      not valid_shape? -> invalid(:invalid_canonical_document)
      not json_value?(document) -> invalid(:non_json_public_value)
      true -> :ok
    end
  end

  defp validate_document(_document), do: invalid(:invalid_canonical_document)

  defp validate_identity(%__MODULE__{id: id, document: document, contract: contract})
       when is_binary(id) and is_map(contract) and not is_struct(contract) do
    if id == document["id"] and id == contract["id"],
      do: :ok,
      else: invalid(:identity_mismatch)
  end

  defp validate_identity(_agent), do: invalid(:identity_mismatch)

  defp validate_intent(%__MODULE__{enabled: enabled, activation: activation})
       when is_boolean(enabled) and activation in [:eager, :lazy],
       do: :ok

  defp validate_intent(_agent), do: invalid(:invalid_runtime_intent)

  defp validate_public_contract(%__MODULE__{} = agent) do
    operations = operations(agent)

    with {:ok, schema} <- Capabilities.json_schema(agent.jido_definition),
         {:ok, expected_operations} <- authored_operations(agent.jido_definition.routes) do
      expected = %{
        "type" => "jidoka.agent.contract",
        "version" => 1,
        "id" => agent.id,
        "schema" => schema,
        "operations" => expected_operations
      }

      cond do
        agent.contract !== expected -> invalid(:public_contract_mismatch)
        not is_list(operations) or operations == [] -> invalid(:invalid_operations)
        not json_value?(agent.contract) -> invalid(:non_json_public_value)
        true -> :ok
      end
    else
      _error -> invalid(:public_contract_mismatch)
    end
  end

  defp validate_initial_state(%__MODULE__{document: document, initial_state: initial_state}) do
    with {:ok, public_state} <- json_safe(initial_state) do
      if public_state === document["initial_state"],
        do: :ok,
        else: invalid(:initial_state_mismatch)
    else
      _error -> invalid(:initial_state_mismatch)
    end
  end

  defp validate_jido_definition(%__MODULE__{
         id: id,
         document: document,
         jido_definition: %Agent{id: nil, state: nil} = definition,
         initial_state: initial_state
       }) do
    with {:ok, encoded} <- Capabilities.encode_agent(definition),
         true <- encoded === document["definition"],
         {:ok, %Agent{id: ^id, state: ^initial_state}} <- Agent.instantiate(definition, id: id) do
      :ok
    else
      _other -> invalid(:jido_definition_mismatch)
    end
  rescue
    _exception -> invalid(:jido_definition_mismatch)
  end

  defp validate_invariant_hash(%__MODULE__{} = agent) do
    if agent.invariant_hash === invariant_hash(agent),
      do: :ok,
      else: invalid(:invariant_mismatch)
  end

  defp authored_operations(routes) do
    routes
    |> Enum.reduce_while({:ok, []}, fn route, {:ok, items} ->
      case Capabilities.operation(route) do
        {:ok, operation} -> {:cont, {:ok, [operation | items]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, items} -> {:ok, Enum.reverse(items)}
      {:error, _reason} = error -> error
    end
  end

  defp plain_map?(value), do: is_map(value) and not is_struct(value)

  defp json_value?(value)
       when is_nil(value) or is_boolean(value) or is_integer(value) or is_float(value),
       do: true

  defp json_value?(value) when is_binary(value), do: String.valid?(value)
  defp json_value?(value) when is_list(value), do: Enum.all?(value, &json_value?/1)

  defp json_value?(value) when is_map(value) and not is_struct(value) do
    Enum.all?(value, fn {key, item} -> is_binary(key) and json_value?(item) end)
  end

  defp json_value?(_value), do: false

  defp json_safe(value) do
    with {:ok, json} <- Jason.encode(value), do: Jason.decode(json)
  end

  defp invariant_hash(agent) do
    :erlang.phash2({
      agent.id,
      agent.document,
      agent.contract,
      agent.jido_definition,
      agent.initial_state,
      agent.enabled,
      agent.activation
    })
  end

  defp valid_id?(id) when is_binary(id) do
    String.valid?(id) and byte_size(id) <= 64 and Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id)
  end

  defp valid_id?(_id), do: false
  defp invalid(reason), do: {:error, {:invalid_derived_agent, reason}}
end
