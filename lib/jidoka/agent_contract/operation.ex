defmodule Jidoka.AgentContract.Operation do
  @moduledoc "One transport-neutral operation exposed by an Agent route."

  @enforce_keys [:signal_type]
  defstruct [:signal_type]

  @type t :: %__MODULE__{signal_type: String.t()}

  @doc "Builds an operation from one exact, unconditional route document."
  @spec from_route(map()) :: {:ok, t()} | {:error, term()}
  def from_route(%{"path" => path, "match" => nil})
      when is_binary(path) and byte_size(path) > 0 do
    if String.contains?(path, "*") do
      {:error, :public_operations_must_be_exact}
    else
      {:ok, %__MODULE__{signal_type: path}}
    end
  end

  def from_route(_route), do: {:error, :public_operations_must_be_exact}
end
