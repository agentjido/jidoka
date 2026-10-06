defmodule Jidoka.Agents.Error do
  @moduledoc false

  defexception code: :storage_error, message: "Agent storage operation failed"

  @type t :: %__MODULE__{code: atom(), message: String.t()}

  @doc false
  @spec storage() :: t()
  def storage, do: %__MODULE__{}
end
