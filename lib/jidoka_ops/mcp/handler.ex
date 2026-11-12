defmodule JidokaOps.MCP.Handler do
  @moduledoc false

  use Arbor.MCP.Server.Handler
  use Arbor.MCP.Server.DSL, name: "jidoka", version: "0.1.0"

  alias Jidoka.Accounts.Scope

  @doc false
  def request_options(conn, _request), do: [scope: conn.assigns.current_scope]

  @doc false
  def principal_id(conn, _request, _token_info), do: conn.assigns.current_scope.user.id

  @impl GenServer
  def init(_args), do: {:ok, %{}}

  @impl Arbor.MCP.Server.Handler
  def handle_list_tools(_cursor, state) do
    with_scope(state, fn scope ->
      case JidokaOps.MCP.list_tools(scope) do
        {:ok, tools} -> {:ok, tools, nil, state}
        {:error, error} -> {:error, error.message, state}
      end
    end)
  end

  @impl Arbor.MCP.Server.Handler
  def handle_call_tool(name, arguments, state) do
    with_scope(state, fn scope ->
      JidokaOps.MCP.call_tool(scope, name, arguments)
      |> reply(state)
    end)
  end

  defp with_scope(state, fun) do
    case Arbor.MCP.Server.Context.current() do
      %Arbor.MCP.Server.RequestContext{application_context: [scope: %Scope{} = scope]} ->
        fun.(scope)

      _missing_scope ->
        {:error, "Authenticated MCP scope is required.", state}
    end
  end

  defp reply({:ok, payload}, state) do
    {:ok,
     %{
       content: [%{type: "text", text: Jason.encode!(payload)}],
       structuredContent: payload
     }, state}
  end

  defp reply({:error, error}, state) do
    {:ok,
     %{
       content: [%{type: "text", text: Jason.encode!(error)}],
       isError: true
     }, state}
  end
end
