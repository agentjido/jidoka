defmodule JidokaOps do
  use Boundary,
    deps: [Jidoka],
    exports: [Operation, Principal, MCP.Plug.BearerAuth, MCP.Supervisor]

  @moduledoc """
  The curated operation boundary for Agents and machine clients.

  JidokaOps owns operation discovery, surface policy, and dispatch. Backend
  state and business rules remain in the public Jidoka contexts that own them.
  Registration does not expose an operation. Each operation names its allowed
  principals and surfaces.
  """

  alias JidokaOps.{Catalog, Operation, Policy, Principal}

  @type surface :: Operation.surface()

  @doc "Lists public descriptions for all operations on one surface."
  @spec list_operations(:all | surface()) :: [map()]
  def list_operations(surface \\ :all)

  def list_operations(:all), do: Catalog.list() |> Enum.map(&Operation.public/1)

  def list_operations(surface) when surface in [:jido_action, :mcp] do
    surface
    |> Catalog.list()
    |> Enum.map(&Operation.public/1)
  end

  @doc "Returns the public description for one exact or latest operation reference."
  @spec describe(Operation.operation_reference()) ::
          {:ok, map()} | {:error, :unknown_operation}
  def describe(reference) do
    with {:ok, operation} <- Catalog.fetch(reference), do: {:ok, Operation.public(operation)}
  end

  @doc "Runs one operation for an authenticated principal on an allowed surface."
  @spec invoke(Principal.t(), Operation.operation_reference() | Operation.t(), map(), surface()) ::
          {:ok, map()} | {:error, term()}
  def invoke(%Principal{} = principal, reference, input, surface)
      when is_map(input) and not is_struct(input) and surface in [:jido_action, :mcp] do
    with {:ok, operation} <- operation(reference),
         :ok <- Policy.authorize(principal, operation, surface),
         do: execute(operation, principal, input)
  end

  def invoke(_principal, _reference, _input, _surface), do: {:error, :invalid_operation_call}

  @doc false
  @spec allowed?(Principal.t(), Operation.t(), surface()) :: boolean()
  def allowed?(%Principal{} = principal, %Operation{} = operation, surface) do
    Policy.allowed?(principal, operation, surface)
  end

  defp operation(%Operation{} = operation), do: {:ok, operation}
  defp operation(reference), do: Catalog.fetch(reference)

  defp execute(%Operation{handler: {module, function}}, principal, input) do
    case apply(module, function, [principal, input]) do
      {:ok, output} when is_map(output) and not is_struct(output) -> {:ok, output}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_operation_result}
    end
  rescue
    _exception -> {:error, :operation_failed}
  catch
    _kind, _reason -> {:error, :operation_failed}
  end
end
