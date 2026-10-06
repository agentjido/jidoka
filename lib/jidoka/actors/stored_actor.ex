defmodule Jidoka.Actors.StoredActor do
  @moduledoc """
  Datastore-neutral Actor data returned by the persistence boundary.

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
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @doc false
  @spec from_record(map()) :: t()
  def from_record(record) when is_map(record) do
    struct!(__MODULE__, Map.take(record, @enforce_keys))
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
    struct!(__MODULE__, Map.merge(attributes, %{inserted_at: timestamp, updated_at: timestamp}))
  end

  @doc "Returns the canonical Actor document."
  @spec document(t()) :: map()
  def document(%__MODULE__{} = actor) do
    actor.definition
    |> Map.put("id", actor.id)
    |> Map.put("name", actor.name)
    |> Map.put("description", actor.description)
    |> Map.put("initial_state", actor.initial_state)
  end

  @doc false
  @spec comparable(t()) :: map()
  def comparable(%__MODULE__{} = actor), do: Map.from_struct(actor)

  @doc false
  @spec canonical(t()) :: map()
  def canonical(%__MODULE__{} = actor) do
    actor
    |> comparable()
    |> Map.drop([:inserted_at, :updated_at])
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
