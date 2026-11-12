defmodule JidokaOps.Policy do
  @moduledoc false

  alias JidokaOps.{Operation, Principal}

  @spec authorize(Principal.t(), Operation.t(), Operation.surface()) ::
          :ok | {:error, :operation_not_allowed}
  def authorize(%Principal{} = principal, %Operation{} = operation, surface) do
    if allowed?(principal, operation, surface),
      do: :ok,
      else: {:error, :operation_not_allowed}
  end

  @spec allowed?(Principal.t(), Operation.t(), Operation.surface()) :: boolean()
  def allowed?(%Principal{kind: kind}, %Operation{} = operation, surface) do
    kind in operation.principals and Operation.available_on?(operation, surface)
  end
end
