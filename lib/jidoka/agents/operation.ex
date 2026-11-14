defmodule Jidoka.Agents.Operation do
  @moduledoc """
  Durable product record for one asynchronous Agent operation.

  The operation ID is also the Jido turn ID. This identity lets Jidoka
  reconcile a stored operation with one exact retained Jido result.
  """

  alias Jidoka.Agents.AgentOperation

  @fields [
    :id,
    :agent_id,
    :idempotency_key,
    :signal,
    :state,
    :result_status,
    :result,
    :completed_at_ms,
    :acknowledged_at,
    :inserted_at,
    :updated_at
  ]
  @enforce_keys [:id, :agent_id, :idempotency_key, :signal, :state, :inserted_at, :updated_at]
  defstruct @fields

  @type state :: :pending | :submitted | :terminal | :acknowledged
  @type result_status :: :committed | :failed | :cancelled | :timed_out

  @type t :: %__MODULE__{
          id: String.t(),
          agent_id: String.t(),
          idempotency_key: String.t(),
          signal: map(),
          state: state(),
          result_status: result_status() | nil,
          result: map() | nil,
          completed_at_ms: non_neg_integer() | nil,
          acknowledged_at: DateTime.t() | nil,
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @doc false
  @spec from_record(AgentOperation.t()) :: t()
  def from_record(%AgentOperation{} = record) do
    struct!(__MODULE__, Map.take(Map.from_struct(record), @fields))
  end
end
