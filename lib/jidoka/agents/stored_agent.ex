defmodule Jidoka.Agents.StoredAgent do
  @moduledoc """
  Datastore-neutral Agent data returned by the persistence boundary.

  This value prevents Ash records and adapter details from entering the
  application and transport layers.
  """

  @enforce_keys [
    :id,
    :name,
    :description,
    :definition,
    :initial_state,
    :enabled,
    :activation,
    :stream_version,
    :definition_version,
    :definition_status,
    :provisioning_status,
    :inserted_at,
    :updated_at
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t(),
          description: String.t(),
          definition: map(),
          initial_state: map(),
          enabled: boolean(),
          activation: :eager | :lazy,
          stream_version: pos_integer(),
          definition_version: pos_integer(),
          definition_status: :ready | :reset_pending,
          provisioning_status: :pending | :ready,
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @doc false
  @spec from_record(map()) :: t()
  def from_record(record) when is_map(record) do
    record
    |> Map.take(@enforce_keys)
    |> Map.put_new(:provisioning_status, :ready)
    |> then(&struct!(__MODULE__, &1))
  end

  @doc false
  @spec from_record(map(), :pending | :ready) :: t()
  def from_record(record, provisioning_status)
      when is_map(record) and provisioning_status in [:pending, :ready] do
    record
    |> Map.take(@enforce_keys)
    |> Map.put(:provisioning_status, provisioning_status)
    |> then(&struct!(__MODULE__, &1))
  end

  @doc false
  @spec attributes_from_document(map(), :eager | :lazy) :: map()
  def attributes_from_document(document, activation) do
    %{
      id: document["id"],
      name: document["name"],
      description: document["description"],
      definition: Map.drop(document, ["id", "name", "description", "initial_state"]),
      initial_state: document["initial_state"],
      enabled: false,
      activation: activation,
      stream_version: 1,
      definition_version: 1,
      definition_status: :ready
    }
  end

  @doc false
  @spec from_document(map(), :eager | :lazy, DateTime.t()) :: t()
  def from_document(document, activation, timestamp) do
    attributes = attributes_from_document(document, activation)

    struct!(
      __MODULE__,
      Map.merge(attributes, %{
        provisioning_status: :ready,
        inserted_at: timestamp,
        updated_at: timestamp
      })
    )
  end

  @doc "Returns the canonical Agent document."
  @spec document(t()) :: map()
  def document(%__MODULE__{} = agent) do
    agent.definition
    |> Map.put("id", agent.id)
    |> Map.put("name", agent.name)
    |> Map.put("description", agent.description)
    |> Map.put("initial_state", agent.initial_state)
  end

  @doc false
  @spec canonical(t()) :: map()
  def canonical(%__MODULE__{} = agent) do
    agent
    |> Map.from_struct()
    |> Map.drop([:provisioning_status, :inserted_at, :updated_at])
  end

  @doc false
  @spec revised_attributes(
          map(),
          :eager | :lazy,
          pos_integer(),
          pos_integer(),
          :ready | :reset_pending
        ) :: map()
  def revised_attributes(
        document,
        activation,
        stream_version,
        definition_version,
        definition_status
      ) do
    document
    |> attributes_from_document(activation)
    |> Map.merge(%{
      stream_version: stream_version,
      definition_version: definition_version,
      definition_status: definition_status
    })
  end
end
