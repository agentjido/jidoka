defmodule Jidoka.Actors.DerivedActor do
  @moduledoc """
  Ephemeral Actor data that is ready for Store and Runtime boundaries.

  `Jidoka.Actors.Lowerer` is the normal constructor. This struct is an
  application trust boundary, not a security capability. Store and Runtime
  boundaries must call `validate/1` before they cause an effect.
  """

  alias Jido.Agent
  alias Jido.Signal.Router.Route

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
            initial_state: %{data: map()},
            enabled: boolean(),
            activation: :eager | :lazy,
            invariant_hash: non_neg_integer()
          }

  @document_fields ~w(type version id name description schema initial_state metadata routes)

  @doc "Returns the public operations from the derived contract."
  @spec operations(t()) :: [map()]
  def operations(%__MODULE__{contract: contract}), do: contract["operations"]

  @doc "Checks structural invariants without lowering the document again."
  @spec validate(term()) :: :ok | {:error, {:invalid_derived_actor, atom()}}
  def validate(%__MODULE__{} = actor) do
    with :ok <- validate_document(actor.document),
         :ok <- validate_identity(actor),
         :ok <- validate_intent(actor),
         :ok <- validate_public_contract(actor),
         :ok <- validate_initial_state(actor),
         :ok <- validate_jido_definition(actor),
         :ok <- validate_invariant_hash(actor) do
      :ok
    end
  end

  def validate(_value), do: invalid(:expected_derived_actor)

  defp validate_document(document)
       when is_map(document) and not is_struct(document) do
    valid_shape? =
      Enum.sort(Map.keys(document)) == Enum.sort(@document_fields) and
        document["type"] == "jidoka.actor" and document["version"] == 1 and
        valid_id?(document["id"]) and is_binary(document["name"]) and
        is_binary(document["description"]) and plain_map?(document["schema"]) and
        plain_map?(document["initial_state"]) and plain_map?(document["metadata"]) and
        is_list(document["routes"]) and document["routes"] != []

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

  defp validate_identity(_actor), do: invalid(:identity_mismatch)

  defp validate_intent(%__MODULE__{enabled: enabled, activation: activation})
       when is_boolean(enabled) and activation in [:eager, :lazy],
       do: :ok

  defp validate_intent(_actor), do: invalid(:invalid_runtime_intent)

  defp validate_public_contract(%__MODULE__{} = actor) do
    operations = operations(actor)

    expected = %{
      "type" => "jidoka.actor.contract",
      "version" => 1,
      "id" => actor.id,
      "schema" => actor.document["schema"],
      "operations" => operations
    }

    cond do
      actor.contract !== expected ->
        invalid(:public_contract_mismatch)

      not is_list(operations) or operations == [] ->
        invalid(:invalid_operations)

      not json_value?(actor.contract) ->
        invalid(:non_json_public_value)

      not operations_agree?(actor.document["routes"], operations) ->
        invalid(:operation_mismatch)

      true ->
        :ok
    end
  end

  defp validate_initial_state(%__MODULE__{document: document, initial_state: initial_state}) do
    if initial_state === %{data: document["initial_state"]},
      do: :ok,
      else: invalid(:initial_state_mismatch)
  end

  defp validate_jido_definition(%__MODULE__{
         id: id,
         document: document,
         jido_definition: definition,
         initial_state: initial_state
       }) do
    with %Agent{
           id: nil,
           module: Agent,
           name: name,
           state: nil,
           description: description,
           metadata: metadata,
           plugins: [],
           routes: routes
         } <- definition,
         true <- name == internal_name(id),
         true <- description == document["description"],
         true <- metadata === document["metadata"],
         true <- routes_agree?(document["routes"], routes),
         {:ok, %Agent{id: ^id, state: ^initial_state}} <-
           Agent.instantiate(definition, id: id, state: initial_state) do
      :ok
    else
      _other -> invalid(:jido_definition_mismatch)
    end
  rescue
    _exception -> invalid(:jido_definition_mismatch)
  end

  defp validate_invariant_hash(%__MODULE__{} = actor) do
    if actor.invariant_hash === invariant_hash(actor),
      do: :ok,
      else: invalid(:invariant_mismatch)
  end

  defp operations_agree?(routes, operations) when length(routes) == length(operations) do
    Enum.zip(routes, operations)
    |> Enum.all?(fn
      {
        %{
          "signal_type" => signal_type,
          "action_id" => action_id,
          "defaults" => defaults,
          "priority" => priority
        },
        %{
          "kind" => "action",
          "signal_type" => signal_type,
          "action_id" => action_id,
          "defaults" => defaults,
          "priority" => priority
        }
      } ->
        true

      _other ->
        false
    end)
  end

  defp operations_agree?(_routes, _operations), do: false

  defp routes_agree?(documents, routes) when length(documents) == length(routes) do
    Enum.zip(documents, routes)
    |> Enum.all?(fn
      {%{"signal_type" => path, "priority" => priority},
       %Route{match: nil, path: path, priority: priority, target: target}} ->
        valid_target?(target)

      _other ->
        false
    end)
  end

  defp routes_agree?(_documents, _routes), do: false

  defp valid_target?(module) when is_atom(module), do: true

  defp valid_target?({module, defaults})
       when is_atom(module) and is_map(defaults) and not is_struct(defaults),
       do: true

  defp valid_target?(_target), do: false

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

  defp invariant_hash(actor) do
    :erlang.phash2({
      actor.id,
      actor.document,
      actor.contract,
      actor.jido_definition,
      actor.initial_state,
      actor.enabled,
      actor.activation
    })
  end

  defp valid_id?(id) when is_binary(id) do
    String.valid?(id) and byte_size(id) <= 64 and Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id)
  end

  defp valid_id?(_id), do: false

  defp internal_name(id), do: "actor_" <> String.replace(id, "-", "_")
  defp invalid(reason), do: {:error, {:invalid_derived_actor, reason}}
end
