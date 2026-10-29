defmodule JidokaMCPTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Accounts.{Scope, User}

  test "lists and calls tools through an owner scope" do
    {:ok, user} = JidokaWeb.ConnCase.register_incomplete_user()
    :ok = JidokaWeb.ConnCase.complete_global_onboarding()
    scope = Scope.for_user(user)

    assert {:ok, tools} = JidokaMCP.list_tools(scope)

    assert Enum.map(tools, & &1.name) == [
             "catalog.list",
             "catalog.search",
             "catalog.get"
           ]

    assert {:ok, %{"items" => [_item], "limit" => 1}} =
             JidokaMCP.call_tool(scope, "catalog.list", %{"limit" => 1})

    assert {:ok, %{"items" => search_items, "query" => "resource"}} =
             JidokaMCP.call_tool(scope, "catalog.search", %{"query" => "resource"})

    assert search_items != []

    assert {:ok, %{"item" => %{"ref" => "mcp:action:mcp.resources.list"}}} =
             JidokaMCP.call_tool(scope, "catalog.get", %{
               "ref" => "mcp:action:mcp.resources.list"
             })
  end

  test "rejects missing and non-owner scopes" do
    assert {:error, %{code: "unauthorized"}} = JidokaMCP.list_tools(nil)

    scope = %Scope{
      profile: Jidoka.Authentication.profile(),
      user: %User{id: "member", account_slot: "member"}
    }

    assert {:error, %{code: "unauthorized"}} = JidokaMCP.list_tools(scope)

    assert {:error, %{code: "unauthorized"}} =
             JidokaMCP.call_tool(scope, "catalog.list", %{})

    assert {:error, %{code: "unauthorized"}} =
             JidokaMCP.call_tool(scope, :invalid, %{})

    assert {:error, %{code: "unauthorized"}} =
             JidokaMCP.call_tool(scope, "catalog.list", :invalid)
  end

  test "rejects owner functions before setup is complete" do
    {:ok, user} = JidokaWeb.ConnCase.register_incomplete_user()
    scope = Scope.for_user(user)

    assert {:error, %{code: "setup_required"}} = JidokaMCP.list_tools(scope)
  end
end
