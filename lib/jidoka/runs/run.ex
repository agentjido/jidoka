defmodule Jidoka.Runs.Run do
  @moduledoc """
  Durable product state for one Jido background execution.

  `jido_run_id` is an opaque execution identity. Jido owns the saved
  continuation and execution result.
  """

  alias Jidoka.Runs.BackgroundRun

  @fields [
    :id,
    :agent_id,
    :idempotency_key,
    :workflow_kind,
    :input,
    :state,
    :jido_run_id,
    :next_wake_at_ms,
    :outcome,
    :failure,
    :published_at,
    :inserted_at,
    :updated_at
  ]

  @enforce_keys [
    :id,
    :agent_id,
    :idempotency_key,
    :workflow_kind,
    :input,
    :state,
    :jido_run_id,
    :inserted_at,
    :updated_at
  ]
  defstruct @fields

  @type state :: :pending | :running | :waiting | :completed | :failed | :uncertain
  @type workflow_kind :: :agent_readiness | :agent_approval | :timer_delivery

  @type t :: %__MODULE__{
          id: String.t(),
          agent_id: String.t(),
          idempotency_key: String.t(),
          workflow_kind: workflow_kind(),
          input: map(),
          state: state(),
          jido_run_id: String.t(),
          next_wake_at_ms: non_neg_integer() | nil,
          outcome: map() | nil,
          failure: map() | nil,
          published_at: DateTime.t() | nil,
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @doc false
  @spec from_record(BackgroundRun.t()) :: t()
  def from_record(%BackgroundRun{} = record) do
    struct!(__MODULE__, Map.take(Map.from_struct(record), @fields))
  end
end
