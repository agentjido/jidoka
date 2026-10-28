defmodule JidokaWeb.MCPHandler do
  @moduledoc """
  Serves the read-only Jidoka catalog through MCP.

  The handler publishes catalog discovery tools only. It does not publish a
  tool that executes a Jido Connect catalog item.
  """

  use Arbor.MCP.Server.Handler
  use Arbor.MCP.Server.DSL, name: "jidoka", version: "0.1.0"

  alias Jidoka.Accounts.{Scope, User}
  alias Jidoka.MCP.Catalog

  @tools [
    %{
      name: "catalog.list",
      description: "List Jido Connect catalog items without executing them.",
      inputSchema: %{
        "type" => "object",
        "properties" => %{
          "limit" => %{"type" => "integer", "minimum" => 1, "maximum" => 200},
          "offset" => %{"type" => "integer", "minimum" => 0},
          "provider" => %{"type" => "string", "minLength" => 1},
          "type" => %{"type" => "string", "enum" => ["action", "trigger"]}
        },
        "additionalProperties" => false
      },
      annotations: %{
        "readOnlyHint" => true,
        "destructiveHint" => false,
        "idempotentHint" => true,
        "openWorldHint" => false
      }
    },
    %{
      name: "catalog.search",
      description: "Search Jido Connect catalog items without executing them.",
      inputSchema: %{
        "type" => "object",
        "properties" => %{
          "query" => %{"type" => "string", "minLength" => 1},
          "limit" => %{"type" => "integer", "minimum" => 1, "maximum" => 200},
          "offset" => %{"type" => "integer", "minimum" => 0},
          "provider" => %{"type" => "string", "minLength" => 1},
          "type" => %{"type" => "string", "enum" => ["action", "trigger"]}
        },
        "required" => ["query"],
        "additionalProperties" => false
      },
      annotations: %{
        "readOnlyHint" => true,
        "destructiveHint" => false,
        "idempotentHint" => true,
        "openWorldHint" => false
      }
    },
    %{
      name: "catalog.get",
      description: "Get the complete public description for one Jido Connect catalog item.",
      inputSchema: %{
        "type" => "object",
        "properties" => %{
          "ref" => %{
            "type" => "string",
            "minLength" => 1,
            "description" => "Stable provider, kind, and operation reference."
          }
        },
        "required" => ["ref"],
        "additionalProperties" => false
      },
      annotations: %{
        "readOnlyHint" => true,
        "destructiveHint" => false,
        "idempotentHint" => true,
        "openWorldHint" => false
      }
    }
  ]

  @doc false
  def request_options(conn, _request), do: [scope: conn.assigns.current_scope]

  @doc false
  def principal_id(conn, _request, _token_info), do: conn.assigns.current_user.id

  @impl GenServer
  def init(_args), do: {:ok, %{}}

  @impl Arbor.MCP.Server.Handler
  def handle_list_tools(_cursor, state) do
    with_authenticated_scope(state, fn state -> {:ok, @tools, nil, state} end)
  end

  @impl Arbor.MCP.Server.Handler
  def handle_call_tool(name, arguments, state) do
    with_authenticated_scope(state, fn state -> call_tool(name, arguments, state) end)
  end

  defp call_tool("catalog.list", arguments, state),
    do: reply(Catalog.list(arguments), state)

  defp call_tool("catalog.search", arguments, state),
    do: reply(Catalog.search(arguments), state)

  defp call_tool("catalog.get", arguments, state),
    do: reply(Catalog.get(arguments), state)

  defp call_tool(name, _arguments, state) do
    reply({:error, %{code: "unknown_tool", message: "Unknown tool: #{name}"}}, state)
  end

  defp with_authenticated_scope(state, fun) do
    case Arbor.MCP.Server.Context.current() do
      %Arbor.MCP.Server.RequestContext{
        application_context: [scope: %Scope{user: %User{account_slot: "owner"}}]
      } ->
        fun.(state)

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
