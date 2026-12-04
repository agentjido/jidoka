defmodule JidokaLinkTest.MCPTest do
  use ExUnit.Case, async: false

  import Mimic, only: [verify_on_exit!: 1]
  import Plug.Conn
  import Plug.Test

  alias Arbor.MCP.HttpPlug
  alias Arbor.MCP.Server.{Context, RequestContext}
  alias JidokaLink.MCP
  alias JidokaLink.MCP.Handler

  @moduletag :unit
  @agent "desk"
  @id "01234567-8901-2345-6789-012345678901"
  @token "jlk_" <> @id <> "." <> String.duplicate("s", 43)
  @grants %{"agents.get" => [@agent], "chat.start" => [@agent]}

  setup :verify_on_exit!

  setup do
    Mimic.copy(Jidoka)
    Mimic.copy(Jidoka.Accounts)
    Mimic.copy(HttpPlug)
    :ok
  end

  test "authenticates before mounting and separates managed credential principals" do
    assert %{status: 401, halted: true} = rejected = MCP.call(conn(:post, "/"), [])
    assert get_resp_header(rejected, "www-authenticate") == ["Bearer"]

    Mimic.expect(Jidoka.Accounts, :authenticate_link_credential, fn @token, "mcp" ->
      {:ok,
       %{
         id: @id,
         owner_id: "owner",
         binding_id: nil,
         grants: @grants,
         expires_at: DateTime.add(DateTime.utc_now(), 3600)
       }}
    end)

    Mimic.expect(HttpPlug, :init, fn opts ->
      assert opts[:principal_id] == "credential:" <> @id
      assert opts[:path] == "/api/mcp"
      assert opts[:allowed_hosts] == ~w(jidoka.example.test localhost 127.0.0.1 ::1)
      assert opts[:handler_opts].principal == {:human, "owner"}
      assert opts[:handler_opts].credential_id == @id
      opts
    end)

    Mimic.expect(HttpPlug, :call, fn conn, _opts -> send_resp(conn, 202, "") end)

    conn =
      :post
      |> conn("/")
      |> put_private(:phoenix_endpoint, __MODULE__)
      |> put_req_header("authorization", "Bearer " <> @token)
      |> MCP.call(MCP.init([]))

    assert conn.status == 202
  end

  test "advertises only enabled tools and maps success and errors to MCP content" do
    state = %{fixture: true}

    assert {:ok, initialized, ^state} =
             Handler.handle_initialize(
               %{
                 "protocolVersion" => "2025-11-25",
                 "capabilities" => %{},
                 "clientInfo" => %{"name" => "test", "version" => "1"}
               },
               state
             )

    assert JSON.decode!(JSON.encode!(initialized))["serverInfo"]["name"] == "Jidoka"

    assert {:error, "Link catalog unavailable", ^state} = Handler.handle_list_tools(nil, state)

    with_context(
      %{
        principal: {:agent, "client"},
        grants: MapSet.new([{"agents.get", @agent}, {"chat.start", @agent}])
      },
      fn ->
        assert {:ok, [%{name: "agents.get", inputSchema: %{"required" => ["id"]}}], nil, ^state} =
                 Handler.handle_list_tools(nil, state)

        Mimic.expect(Jidoka, :get_agent_definition, fn @agent ->
          {:ok,
           %{
             id: @agent,
             document: %{"name" => "Desk"},
             definition_version: 1,
             stream_version: 1,
             created_at: ~U[2026-12-03 12:00:00Z]
           }}
        end)

        assert {:ok,
                %{
                  isError: false,
                  structuredContent: %{"id" => @agent, "stream_version" => 1} = saved,
                  content: [%{type: "text", text: json}]
                }, ^state} =
                 Handler.handle_call_tool("agents.get", %{"id" => @agent}, state)

        assert JSON.decode!(json) == saved

        assert {:ok,
                %{
                  isError: true,
                  structuredContent: %{"code" => "forbidden"},
                  content: [%{text: error}]
                }, ^state} =
                 Handler.handle_call_tool("agents.get", %{"id" => "someone-else"}, state)

        assert JSON.decode!(error) == %{"code" => "forbidden"}

        assert {:error, %{code: -32_602}, ^state} =
                 Handler.handle_call_tool("chat.start", %{"agent_id" => @agent}, state)
      end
    )
  end

  test "rechecks that a managed credential is active before returning a tool result" do
    Mimic.expect(Jidoka.Accounts, :link_credential_active?, fn @id -> true end)
    Mimic.expect(Jidoka.Accounts, :link_credential_active?, fn @id -> false end)
    Mimic.expect(Jidoka, :get_agent_definition, fn @agent -> {:error, :agent_not_found} end)

    with_context(
      %{
        principal: {:human, "owner"},
        grants: MapSet.new([{"agents.get", @agent}]),
        credential_id: @id
      },
      fn ->
        assert {:error, "Link credential expired or was revoked", :state} =
                 Handler.handle_call_tool("agents.get", %{"id" => @agent}, :state)
      end
    )
  end

  def host, do: "jidoka.example.test"

  defp with_context(context, callback) do
    Context.with_context(
      %RequestContext{
        method: "tools/call",
        request_id: 1,
        request?: true,
        era: :legacy,
        application_context: context
      },
      callback
    )
  end
end
