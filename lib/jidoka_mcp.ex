defmodule JidokaMCP do
  use Boundary,
    deps: [Jidoka],
    exports: [Plug.BearerAuth, Supervisor]

  @moduledoc """
  The user-scoped MCP API for Jidoka.

  This is the only public boundary for MCP tools. Transport adapters pass a
  trusted Jidoka account scope to this module. Tool policy and dispatch remain
  separate from the core Jidoka API.
  """

  alias Jidoka.Accounts
  alias Jidoka.Accounts.{Scope, User}
  alias JidokaMCP.{Authentication, Catalog}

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

  @type error :: %{required(:code) => String.t(), required(:message) => String.t()}

  defdelegate issue_token(user), to: Authentication
  defdelegate authenticate(token), to: Authentication
  defdelegate revoke_token(token), to: Authentication
  defdelegate token_scope(), to: Authentication, as: :scope

  @doc "Returns the MCP tools that one authenticated user can use."
  @spec list_tools(Scope.t()) :: {:ok, [map()]} | {:error, error()}
  def list_tools(%Scope{} = scope) do
    with :ok <- authorize(scope), do: {:ok, @tools}
  end

  def list_tools(_scope), do: unauthorized()

  @doc "Runs one named MCP function inside an authenticated user scope."
  @spec call_tool(Scope.t(), String.t(), map()) :: {:ok, map()} | {:error, error()}
  def call_tool(%Scope{} = scope, name, arguments)
      when is_binary(name) and is_map(arguments) do
    with :ok <- authorize(scope), do: dispatch(name, arguments)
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

  defp dispatch("catalog.list", arguments), do: Catalog.list(arguments)
  defp dispatch("catalog.search", arguments), do: Catalog.search(arguments)
  defp dispatch("catalog.get", arguments), do: Catalog.get(arguments)

  defp dispatch(name, _arguments) do
    error("unknown_tool", "Unknown tool: #{name}")
  end

  defp unauthorized do
    error("unauthorized", "An authenticated owner scope is required.")
  end

  defp setup_required do
    error("setup_required", "Jidoka setup must be completed before MCP can be used.")
  end

  defp error(code, message), do: {:error, %{code: code, message: message}}
end
