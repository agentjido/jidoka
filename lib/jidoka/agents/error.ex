defmodule Jidoka.Agents.Error do
  @moduledoc false

  defexception code: :storage_error, message: "Agent storage operation failed"

  @type t :: %__MODULE__{code: atom(), message: String.t()}

  @doc false
  @spec storage() :: t()
  def storage, do: %__MODULE__{}

  @doc false
  @spec legacy_read_mismatch(atom()) :: t()
  def legacy_read_mismatch(operation) do
    %__MODULE__{
      code: :legacy_read_mismatch,
      message: "Agent #{operation} result does not match the legacy schema"
    }
  end
end
