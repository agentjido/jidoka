defmodule Jidoka.AgentContract do
  @moduledoc """
  A transport-neutral description of one Agent's public operations.

  HTTP, socket, and other inbound adapters consume this contract. The contract
  contains no process identifiers and no transport-specific paths or events.
  """

  alias Jidoka.AgentContract.Operation
  alias Jidoka.AgentSpec

  @enforce_keys [:identity, :external_id, :name, :description, :operations]
  defstruct [:identity, :external_id, :name, :description, :operations]

  @type t :: %__MODULE__{
          identity: atom(),
          external_id: String.t(),
          name: String.t(),
          description: String.t() | nil,
          operations: [Operation.t()]
        }

  @doc "Builds the public contract from exact routes in an Agent document."
  @spec from_spec(AgentSpec.t()) :: {:ok, t()} | {:error, term()}
  def from_spec(%AgentSpec{identity: identity, document: document}) do
    with %{"name" => name, "description" => description, "routes" => routes}
         when is_binary(name) and is_list(routes) <- document,
         {:ok, operations} <- operations(routes) do
      {:ok,
       %__MODULE__{
         identity: identity,
         external_id: Atom.to_string(identity),
         name: name,
         description: description,
         operations: operations
       }}
    else
      _other -> {:error, :invalid_agent_contract}
    end
  end

  defp operations(routes) do
    Enum.reduce_while(routes, {:ok, []}, fn route, {:ok, operations} ->
      case Operation.from_route(route) do
        {:ok, operation} -> {:cont, {:ok, [operation | operations]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, operations} -> {:ok, Enum.reverse(operations)}
      error -> error
    end
  end
end
