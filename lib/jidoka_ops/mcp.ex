defmodule JidokaOps.MCP do
  @moduledoc """
  The user-scoped MCP adapter for JidokaOps.

  Transport adapters pass a trusted Jidoka account scope to this module.
  JidokaOps owns operation discovery, policy, and dispatch.
  """

  alias Jidoka.Accounts
  alias Jidoka.Accounts.{Scope, User}
  alias JidokaOps.{Catalog, Operation, Principal}
  alias JidokaOps.MCP.Authentication

  @type error :: %{required(:code) => String.t(), required(:message) => String.t()}

  defdelegate issue_token(user), to: Authentication
  defdelegate authenticate(token), to: Authentication
  defdelegate revoke_token(token), to: Authentication
  defdelegate token_scope(), to: Authentication, as: :scope

  @doc "Returns the MCP tools that one authenticated user can use."
  @spec list_tools(Scope.t()) :: {:ok, [map()]} | {:error, error()}
  def list_tools(%Scope{} = scope) do
    with :ok <- authorize(scope),
         {:ok, principal} <- Principal.owner(scope) do
      tools =
        :mcp
        |> Catalog.list()
        |> Enum.filter(&JidokaOps.allowed?(principal, &1, :mcp))
        |> Enum.map(&Operation.mcp_tool!/1)

      {:ok, tools}
    end
  end

  def list_tools(_scope), do: unauthorized()

  @doc "Runs one named MCP function inside an authenticated user scope."
  @spec call_tool(Scope.t(), String.t(), map()) :: {:ok, map()} | {:error, error()}
  def call_tool(%Scope{} = scope, name, arguments)
      when is_binary(name) and is_map(arguments) do
    with :ok <- authorize(scope),
         {:ok, principal} <- Principal.owner(scope),
         {:ok, operation} <- Catalog.fetch_surface(:mcp, name) do
      principal
      |> JidokaOps.invoke(operation, arguments, :mcp)
      |> operation_result()
    else
      {:error, :unknown_operation} -> error("unknown_tool", "Unknown tool: #{name}")
      {:error, :invalid_principal} -> unauthorized()
      {:error, %{code: _code, message: _message}} = error -> error
    end
  end

  def call_tool(_scope, _name, _arguments), do: unauthorized()

  defp authorize(%Scope{user: %User{} = user}) do
    if Accounts.owner?(user) do
      case Jidoka.Onboarding.access(:mcp, user) do
        :allow -> :ok
        {:deny, :setup_required} -> setup_required()
        {:deny, _reason} -> unauthorized()
      end
    else
      unauthorized()
    end
  end

  defp authorize(_scope), do: unauthorized()

  defp unauthorized do
    error("unauthorized", "An authenticated owner scope is required.")
  end

  defp setup_required do
    error("setup_required", "Jidoka setup must be completed before MCP can be used.")
  end

  defp operation_result({:ok, _payload} = result), do: result
  defp operation_result({:error, %{code: _code, message: _message}} = error), do: error
  defp operation_result({:error, :operation_not_allowed}), do: unauthorized()
  defp operation_result({:error, _reason}), do: error("operation_failed", "The operation failed.")

  defp error(code, message), do: {:error, %{code: code, message: message}}
end
