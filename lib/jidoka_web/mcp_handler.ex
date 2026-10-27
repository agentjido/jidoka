defmodule JidokaWeb.MCPHandler do
  @moduledoc """
  Serves the read-only Jidoka catalog through MCP.

  The handler publishes catalog discovery tools only. It does not publish a
  tool that executes a Jido Connect catalog item.
  """

  use ExMCP.Server.Handler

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

  @impl GenServer
  def init(scope: %Scope{user: %User{}} = scope), do: {:ok, %{scope: scope}}

  def init(_opts), do: {:stop, :missing_authenticated_scope}

  @impl ExMCP.Server.Handler
  def handle_initialize(params, state) do
    result =
      ExMCP.Protocol.Initialize.build_initialize_result(params, %{
        serverInfo: %{name: "jidoka", version: app_version()},
        capabilities: %{tools: %{listChanged: false}}
      })

    {:ok, result, state}
  end

  @impl ExMCP.Server.Handler
  def handle_list_tools(_cursor, state), do: {:ok, @tools, nil, state}

  @impl ExMCP.Server.Handler
  def handle_call_tool("catalog.list", arguments, state),
    do: reply(Catalog.list(arguments), state)

  def handle_call_tool("catalog.search", arguments, state),
    do: reply(Catalog.search(arguments), state)

  def handle_call_tool("catalog.get", arguments, state),
    do: reply(Catalog.get(arguments), state)

  def handle_call_tool(name, _arguments, state) do
    reply({:error, %{code: "unknown_tool", message: "Unknown tool: #{name}"}}, state)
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

  defp app_version do
    case Application.spec(:jidoka, :vsn) do
      nil -> "0.1.0"
      version -> to_string(version)
    end
  end
end
