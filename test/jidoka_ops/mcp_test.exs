defmodule JidokaOps.MCPTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Accounts.{Scope, User}

  test "lists and calls tools through an owner scope" do
    {:ok, user} = JidokaWeb.ConnCase.register_incomplete_user()
    :ok = JidokaWeb.ConnCase.complete_global_onboarding()
    scope = Scope.for_user(user)

    assert {:ok, tools} = JidokaOps.MCP.list_tools(scope)

    assert Enum.map(tools, & &1.name) == [
             "catalog.list",
             "catalog.search",
             "catalog.get"
           ]

    assert {:ok, %{"items" => [_item], "limit" => 1}} =
             JidokaOps.MCP.call_tool(scope, "catalog.list", %{"limit" => 1})

    assert {:ok, %{"items" => search_items, "query" => "resource"}} =
             JidokaOps.MCP.call_tool(scope, "catalog.search", %{"query" => "resource"})

    assert search_items != []

    assert {:ok, %{"item" => %{"ref" => "mcp:action:mcp.resources.list"}}} =
             JidokaOps.MCP.call_tool(scope, "catalog.get", %{
               "ref" => "mcp:action:mcp.resources.list"
             })
  end

  test "rejects missing and non-owner scopes" do
    assert {:error, %{code: "unauthorized"}} = JidokaOps.MCP.list_tools(nil)

    scope = %Scope{
      profile: Jidoka.Authentication.profile(),
      user: %User{id: "member", node_owner: false}
    }

    assert {:error, %{code: "unauthorized"}} = JidokaOps.MCP.list_tools(scope)

    assert {:error, %{code: "unauthorized"}} =
             JidokaOps.MCP.call_tool(scope, "catalog.list", %{})

    assert {:error, %{code: "unauthorized"}} =
             JidokaOps.MCP.call_tool(scope, :invalid, %{})

    assert {:error, %{code: "unauthorized"}} =
             JidokaOps.MCP.call_tool(scope, "catalog.list", :invalid)
  end

  test "rejects owner functions before setup is complete" do
    {:ok, user} = JidokaWeb.ConnCase.register_incomplete_user()
    scope = Scope.for_user(user)

    assert {:error, %{code: "setup_required"}} = JidokaOps.MCP.list_tools(scope)
  end

  test "does not expose Agent Signal operations through MCP" do
    {:ok, user} = JidokaWeb.ConnCase.register_incomplete_user()
    :ok = JidokaWeb.ConnCase.complete_global_onboarding()
    scope = Scope.for_user(user)

    assert {:error, %{code: "unknown_tool"}} =
             JidokaOps.MCP.call_tool(scope, "send_signal", %{})
  end
end
