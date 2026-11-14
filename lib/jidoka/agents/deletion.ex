defmodule Jidoka.Agents.Deletion do
  @moduledoc """
  Saved progress for one permanent Agent deletion.

  A completed value is the retained product tombstone for the Agent identity.
  """

  alias Jidoka.Agents.AgentDeletion

  @fields [
    :agent_id,
    :state,
    :definition_fingerprint,
    :last_stream_version,
    :last_definition_version,
    :runtime_deleted_at,
    :deleted_at,
    :inserted_at,
    :updated_at
  ]

  @enforce_keys [
    :agent_id,
    :state,
    :definition_fingerprint,
    :last_stream_version,
    :last_definition_version,
    :inserted_at,
    :updated_at
  ]
  defstruct @fields

  @type state :: :blocking | :inactive | :runtime_deleted | :completed

  @type t :: %__MODULE__{
          agent_id: String.t(),
          state: state(),
          definition_fingerprint: String.t(),
          last_stream_version: pos_integer(),
          last_definition_version: pos_integer(),
          runtime_deleted_at: DateTime.t() | nil,
          deleted_at: DateTime.t() | nil,
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @doc false
  @spec from_record(AgentDeletion.t()) :: t()
  def from_record(%AgentDeletion{} = record) do
    struct!(__MODULE__, Map.take(Map.from_struct(record), @fields))
  end
end
