defmodule JidokaWeb.MCPTest do
  use JidokaWeb.ConnCase, async: false

  @moduletag authenticated: false

  @token String.duplicate("m", 32)
  @version "2025-11-25"

  setup do
    previous = Application.fetch_env!(:jidoka, :link_clients)
    on_exit(fn -> Application.put_env(:jidoka, :link_clients, previous) end)

    Application.put_env(:jidoka, :link_clients, [
      %{
        "id" => "mcp-agent",
        "token" => @token,
        "grants" => %{
          "agents.create" => ["mcp-managed"],
          "agents.get" => ["mcp-managed"],
          "chat.start" => ["mcp-managed"]
        }
      }
    ])

    :ok
  end

  test "MCP authenticates, lists allowed tools, and calls them through Link" do
    anonymous = build_conn() |> put_req_header("content-type", "application/json")
    assert response(post(anonymous, "/api/mcp", "{}"), 401) == ""

    initialized =
      rpc("initialize", %{
        "protocolVersion" => @version,
        "capabilities" => %{},
        "clientInfo" => %{"name" => "jidoka-test", "version" => "1"}
      })

    assert %{"result" => %{"serverInfo" => %{"name" => "Jidoka"}, "protocolVersion" => @version}} =
             json_response(initialized, 200)

    session = initialized |> get_resp_header("mcp-session-id") |> List.first()
    assert response(rpc("notifications/initialized", %{}, session, nil), 202) == ""

    assert %{"result" => %{"tools" => tools}} =
             json_response(rpc("tools/list", %{}, session), 200)

    assert Enum.map(tools, & &1["name"]) == ["agents.get", "agents.create"]

    assert %{"result" => %{"structuredContent" => %{"id" => "mcp-managed"}}} =
             tool("agents.create", %{"id" => "mcp-managed", "name" => "MCP Managed"}, session)

    assert %{"result" => %{"structuredContent" => %{"stream_version" => 1}}} =
             tool("agents.get", %{"id" => "mcp-managed"}, session)

    assert %{"result" => %{"isError" => true, "structuredContent" => %{"code" => "forbidden"}}} =
             tool("agents.get", %{"id" => "other-agent"}, session)

    assert %{"error" => _details} = tool("chat.start", %{"agent_id" => "mcp-managed"}, session)

    assert %{"error" => _details} =
             tool(
               "subscriptions.subscribe",
               %{"event" => "chat.changed", "target" => "room"},
               session
             )
  end

  test "two managed credentials for one owner cannot share an MCP session" do
    {:ok, owner} = Jidoka.Accounts.claim_local_owner("Owner", "owner@jidoka.test")
    :ok = complete_global_onboarding()
    scope = JidokaLink.authentication({:scope, owner})

    input = %{
      "label" => "MCP fixture",
      "transport" => "mcp",
      "grants" => %{"agents.create" => ["managed-mcp"]}
    }

    assert {:ok, first} = JidokaLink.authentication({:issue_link_credential, scope, input})
    assert {:ok, second} = JidokaLink.authentication({:issue_link_credential, scope, input})

    initialized =
      rpc(
        "initialize",
        %{
          "protocolVersion" => @version,
          "capabilities" => %{},
          "clientInfo" => %{"name" => "managed-test", "version" => "1"}
        },
        nil,
        1,
        first.token
      )

    assert %{"result" => _result} = json_response(initialized, 200)
    [session] = get_resp_header(initialized, "mcp-session-id")
    assert response(rpc("notifications/initialized", %{}, session, nil, first.token), 202) == ""

    assert %{"result" => %{"tools" => [%{"name" => "agents.create"}]}} =
             json_response(rpc("tools/list", %{}, session, 2, first.token), 200)

    assert response(rpc("tools/list", %{}, session, 2, second.token), 404)

    assert :ok = JidokaLink.authentication({:revoke_link_credential, scope, first.id})
    assert response(rpc("tools/list", %{}, session, 3, first.token), 401) == ""
  end

  defp tool(name, args, session) do
    "tools/call"
    |> rpc(%{"name" => name, "arguments" => args}, session)
    |> json_response(200)
  end

  defp rpc(
         method,
         params,
         session \\ nil,
         id \\ System.unique_integer([:positive]),
         token \\ @token
       ) do
    conn = %{build_conn() | host: "localhost"}

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> token)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("accept", "application/json, text/event-stream")
      |> put_req_header("mcp-protocol-version", @version)

    conn = if session, do: put_req_header(conn, "mcp-session-id", session), else: conn
    request = %{"jsonrpc" => "2.0", "method" => method, "params" => params}
    request = if id, do: Map.put(request, "id", id), else: request
    post(conn, "/api/mcp", JSON.encode!(request))
  end
end
