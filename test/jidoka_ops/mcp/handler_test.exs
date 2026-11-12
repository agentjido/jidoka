defmodule JidokaOps.MCP.HandlerTest do
  use JidokaWeb.ConnCase, async: false

  alias Jidoka.Accounts.{Scope, User}
  alias JidokaOps.MCP
  alias JidokaOps.MCP.Handler, as: MCPHandler
  alias Arbor.MCP.Server.{Context, RequestContext}

  @moduletag authenticated: false

  test "POST /api/mcp requires a bearer token", %{conn: conn} do
    conn = post_mcp(conn, request(1, "initialize", initialize_params()))

    assert %{
             "error" => %{
               "code" => "unauthorized",
               "message" => "A valid MCP bearer token is required."
             }
           } = json_response(conn, 401)

    assert [~s(Bearer realm="jidoka-mcp")] = get_resp_header(conn, "www-authenticate")
    assert ["no-store"] = get_resp_header(conn, "cache-control")
  end

  test "POST /api/mcp rejects an invalid or revoked bearer token", %{conn: conn} do
    invalid_conn =
      conn
      |> put_bearer("not-a-token")
      |> post_mcp(request(1, "initialize", initialize_params()))

    assert %{"error" => %{"code" => "unauthorized"}} = json_response(invalid_conn, 401)

    user = register_owner()
    assert {:ok, token} = MCP.issue_token(user)
    assert :ok = MCP.revoke_token(token)

    revoked_conn =
      build_conn()
      |> put_bearer(token)
      |> post_mcp(request(2, "initialize", initialize_params()))

    assert %{"error" => %{"code" => "unauthorized"}} = json_response(revoked_conn, 401)
  end

  test "POST /api/mcp rejects a user bearer token without the MCP scope", %{conn: conn} do
    user = register_owner()

    assert {:ok, token, _claims} =
             AshAuthentication.Jwt.token_for_user(
               user,
               %{"purpose" => "user"},
               purpose: :user
             )

    conn =
      conn
      |> put_bearer(token)
      |> post_mcp(request(1, "initialize", initialize_params()))

    assert %{"error" => %{"code" => "unauthorized"}} = json_response(conn, 401)
  end

  test "POST /api/mcp returns setup_required before global completion", %{conn: conn} do
    user = register_incomplete_owner()

    assert {:ok, token, _claims} =
             AshAuthentication.Jwt.token_for_user(
               user,
               %{
                 "jidoka_api" => "mcp",
                 "jidoka_profile" => Atom.to_string(Jidoka.Authentication.profile()),
                 "purpose" => "user",
                 "scope" => MCP.token_scope()
               },
               purpose: :user
             )

    conn =
      conn
      |> put_bearer(token)
      |> post_mcp(request(1, "initialize", initialize_params()))

    assert %{
             "error" => %{
               "code" => "setup_required",
               "message" => "Jidoka setup must be completed before MCP can be used."
             }
           } = json_response(conn, 503)

    refute conn.resp_body =~ user.id
    assert ["no-store"] = get_resp_header(conn, "cache-control")
  end

  test "POST /api/mcp publishes only read-only catalog tools", %{conn: conn} do
    user = register_owner()
    assert {:ok, token} = MCP.issue_token(user)

    conn =
      conn
      |> put_bearer(token)
      |> post_mcp(request(1, "initialize", initialize_params()))

    assert %{"result" => %{"serverInfo" => %{"name" => "jidoka"}}} =
             json_response(conn, 200)

    assert [session_id] = get_resp_header(conn, "mcp-session-id")

    conn =
      build_conn()
      |> put_bearer(token)
      |> put_req_header("mcp-session-id", session_id)
      |> post_mcp(request(2, "tools/list", %{}))

    assert %{"result" => %{"tools" => tools}} = json_response(conn, 200)

    assert Enum.map(tools, & &1["name"]) == [
             "catalog.list",
             "catalog.search",
             "catalog.get"
           ]

    assert Enum.all?(tools, & &1["annotations"]["readOnlyHint"])
    refute Enum.any?(tools, &(&1["name"] in ["catalog.call", "catalog.execute"]))
  end

  test "POST /api/mcp supports ArborMCP modern discovery and stateless tools", %{conn: conn} do
    user = register_owner()
    assert {:ok, token} = MCP.issue_token(user)

    conn =
      conn
      |> put_bearer(token)
      |> put_req_header("mcp-protocol-version", "2026-07-28")
      |> put_req_header("mcp-method", "server/discover")
      |> post_mcp(request(1, "server/discover", modern_params()))

    assert %{
             "result" => %{
               "supportedVersions" => versions,
               "_meta" => %{
                 "io.modelcontextprotocol/serverInfo" => %{"name" => "jidoka"}
               }
             }
           } = json_response(conn, 200)

    assert "2026-07-28" in versions
    assert get_resp_header(conn, "mcp-session-id") == []

    conn =
      build_conn()
      |> put_bearer(token)
      |> put_req_header("mcp-protocol-version", "2026-07-28")
      |> put_req_header("mcp-method", "tools/list")
      |> post_mcp(request(2, "tools/list", modern_params()))

    assert %{"result" => %{"tools" => tools}} = json_response(conn, 200)

    assert Enum.sort(Enum.map(tools, & &1["name"])) ==
             Enum.sort(["catalog.list", "catalog.search", "catalog.get"])
  end

  test "POST /api/mcp accepts the case-insensitive bearer scheme", %{conn: conn} do
    user = register_owner()
    assert {:ok, token} = MCP.issue_token(user)

    conn =
      conn
      |> put_req_header("authorization", "bearer #{token}")
      |> post_mcp(request(1, "initialize", initialize_params()))

    assert %{"result" => %{"serverInfo" => %{"name" => "jidoka"}}} =
             json_response(conn, 200)
  end

  test "POST /api/mcp rejects malformed authorization headers" do
    for header <- ["Bearer", "Bearer ", "Bearer token with spaces", "Basic token"] do
      conn =
        build_conn()
        |> put_req_header("authorization", header)
        |> post_mcp(request(1, "initialize", initialize_params()))

      assert %{"error" => %{"code" => "unauthorized"}} = json_response(conn, 401)
    end
  end

  test "the catalog list tool returns structured catalog data" do
    scope = register_owner() |> Scope.for_user()
    assert {:ok, state} = MCPHandler.init(scope: scope)

    result =
      with_test_context(scope, fn ->
        MCPHandler.handle_call_tool("catalog.list", %{"limit" => 2}, state)
      end)

    assert {:ok, %{structuredContent: payload}, ^state} = result

    assert %{"items" => [_, _], "limit" => 2, "total" => total} = payload
    assert total >= 2
  end

  test "unknown tools return an MCP tool error" do
    scope = register_owner() |> Scope.for_user()
    assert {:ok, state} = MCPHandler.init(scope: scope)

    result =
      with_test_context(scope, fn ->
        MCPHandler.handle_call_tool("catalog.execute", %{}, state)
      end)

    assert {:ok, %{isError: true, content: [%{text: json}]}, ^state} = result

    assert %{"code" => "unknown_tool"} = Jason.decode!(json)
  end

  test "handler helpers read the authenticated request scope" do
    scope = register_owner() |> Scope.for_user()
    conn = Plug.Conn.assign(build_conn(), :current_scope, scope)

    assert MCPHandler.request_options(conn, %{}) == [scope: scope]
    assert MCPHandler.principal_id(conn, %{}, nil) == scope.user.id
  end

  test "handler rejects calls without an authenticated request scope" do
    assert {:ok, state} = MCPHandler.init([])

    context = %RequestContext{
      method: "tools/call",
      request_id: 1,
      request?: true,
      era: :modern,
      application_context: []
    }

    assert {:error, "Authenticated MCP scope is required.", ^state} =
             Context.with_context(context, fn ->
               MCPHandler.handle_call_tool("catalog.list", %{}, state)
             end)
  end

  test "handler returns a list error while setup is incomplete" do
    scope = register_incomplete_owner() |> Scope.for_user()
    assert {:ok, state} = MCPHandler.init([])

    result =
      with_test_context(scope, fn ->
        MCPHandler.handle_list_tools(nil, state)
      end)

    assert {:error, "Jidoka setup must be completed before MCP can be used.", ^state} = result
  end

  defp request(id, method, params) do
    %{"jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params}
  end

  defp initialize_params do
    %{
      "protocolVersion" => "2025-11-25",
      "capabilities" => %{},
      "clientInfo" => %{"name" => "jidoka-test", "version" => "1.0.0"}
    }
  end

  defp modern_params do
    %{
      "_meta" => %{
        "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
        "io.modelcontextprotocol/clientCapabilities" => %{},
        "io.modelcontextprotocol/clientInfo" => %{
          "name" => "jidoka-modern-test",
          "version" => "1.0.0"
        }
      }
    }
  end

  defp post_mcp(conn, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post("/api/mcp", Jason.encode!(request))
  end

  defp put_bearer(conn, token),
    do: put_req_header(conn, "authorization", "Bearer #{token}")

  defp register_owner do
    user = register_incomplete_owner()
    :ok = JidokaWeb.ConnCase.complete_global_onboarding()
    user
  end

  defp register_incomplete_owner do
    strategy = AshAuthentication.Info.strategy!(User, Jidoka.Authentication.strategy())

    params = %{
      "email" => "owner-#{System.unique_integer([:positive])}@example.test",
      "password" => "correct horse battery staple"
    }

    params =
      if strategy.confirmation_required? do
        Map.put(params, "password_confirmation", "correct horse battery staple")
      else
        params
      end

    {:ok, user} = AshAuthentication.Strategy.action(strategy, :register, params)

    user
  end

  defp with_test_context(scope, fun) do
    context = %RequestContext{
      method: "tools/call",
      request_id: 1,
      request?: true,
      era: :modern,
      application_context: [scope: scope]
    }

    Context.with_context(context, fun)
  end
end
