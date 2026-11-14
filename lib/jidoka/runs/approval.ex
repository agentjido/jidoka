defmodule Jidoka.Runs.Approval do
  @moduledoc "Durable product state for one human approval request."

  alias Jidoka.Runs.ApprovalRequest

  @fields [
    :run_id,
    :prompt,
    :details,
    :state,
    :decision_key,
    :decision,
    :decision_data,
    :decided_at,
    :signalled_at,
    :inserted_at,
    :updated_at
  ]

  @enforce_keys [:run_id, :prompt, :details, :state, :inserted_at, :updated_at]
  defstruct @fields

  @type decision :: :approved | :denied
  @type state :: :pending | :decided

  @type t :: %__MODULE__{
          run_id: String.t(),
          prompt: String.t(),
          details: map(),
          state: state(),
          decision_key: String.t() | nil,
          decision: decision() | nil,
          decision_data: map() | nil,
          decided_at: DateTime.t() | nil,
          signalled_at: DateTime.t() | nil,
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @doc false
  @spec from_record(ApprovalRequest.t()) :: t()
  def from_record(%ApprovalRequest{} = record) do
    struct!(__MODULE__, Map.take(Map.from_struct(record), @fields))
  end
end
