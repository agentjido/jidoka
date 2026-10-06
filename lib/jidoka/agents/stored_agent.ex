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
    :version,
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
          version: pos_integer(),
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @doc false
  @spec from_record(map()) :: t()
  def from_record(record) when is_map(record) do
    struct!(__MODULE__, Map.take(record, @enforce_keys))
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
  @spec comparable(t()) :: map()
  def comparable(%__MODULE__{} = agent), do: Map.from_struct(agent)
end
