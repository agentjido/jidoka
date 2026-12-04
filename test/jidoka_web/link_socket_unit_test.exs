defmodule JidokaWeb.LinkSocketUnitTest do
  use ExUnit.Case, async: false
  use Mimic

  import Plug.Conn
  import Plug.Test, only: [conn: 2]

  alias JidokaLink, as: Link
  alias JidokaWeb.{LinkSocket, LinkUpgrade}

  @moduletag :unit
  @context %{principal: {:agent, "scout"}}
  @events Map.put(@context, :event_stream, "stream")
  @message {:jidoka_link_event, "stream", %{type: "jidoka.link.event.chat.changed"}}

  describe "HTTP upgrade" do
    setup do
      unless Process.whereis(JidokaWeb.Endpoint) do
        {:ok, _} = Application.ensure_all_started(:phoenix)
        start_supervised!({JidokaWeb.Endpoint, server: false})
      end

      :ok
    end

    test "requires one valid protocol token before it requests Link authorization" do
      assert LinkUpgrade.init(:upgrade) == :upgrade

      for protocol <- [nil, "phoenix", "phoenix, base64url.bearer.phx.?"] do
        assert %{halted: true, status: 403} =
                 protocol |> upgrade_conn() |> LinkUpgrade.call(:upgrade)
      end

      expect(Link, :authentication, fn {:external_context, "expired", "link"} ->
        {:error, :expired}
      end)

      expired =
        upgrade_conn(
          "phoenix, base64url.bearer.phx." <> Base.url_encode64("expired", padding: false)
        )

      assert %{halted: true, status: 403} = LinkUpgrade.call(expired, :upgrade)
    end

    test "checks the upgrade handshake after Link authorization" do
      protocol = "phoenix, base64url.bearer.phx." <> Base.url_encode64("token", padding: false)
      request = upgrade_conn(protocol)

      expect(Link, :authentication, 2, fn {:external_context, "token", "link"} ->
        {:ok, @context}
      end)

      assert %{halted: true, status: 400} = LinkUpgrade.call(request, :upgrade)

      request = %{request | req_headers: [{"host", "localhost"} | request.req_headers]}

      upgraded =
        request
        |> put_req_header("connection", "upgrade")
        |> put_req_header("upgrade", "websocket")
        |> put_req_header("sec-websocket-key", Base.encode64(<<0::128>>))
        |> put_req_header("sec-websocket-version", "13")
        |> LinkUpgrade.call(:upgrade)

      assert %{halted: true, state: :upgraded} = upgraded
      assert get_resp_header(upgraded, "sec-websocket-protocol") == ["phoenix"]
    end
  end

  test "passes the token to Link and opens a stream only while the credential is active" do
    expect(Link, :authentication, fn {:external_context, "expired", "link"} ->
      {:error, :expired}
    end)

    assert :error = LinkSocket.connect(%{connect_info: %{auth_token: "expired"}})
    assert :error = LinkSocket.connect(%{connect_info: %{}})

    expect(Link, :authentication, fn {:external_context, "token", "link"} -> {:ok, @context} end)
    expect(Link, :watch_credential, fn @context -> :ok end)
    expect(Link, :credential_active?, fn @context -> true end)
    expect(Link, :open_events, fn @context -> {:ok, @events} end)

    assert {:ok, @context} = LinkSocket.connect(%{connect_info: %{auth_token: "token"}})
    assert {:ok, @events} = LinkSocket.init(@context)
  end

  test "closes the transport when a credential is revoked between request and reply" do
    expect(Link, :credential_active?, fn @events -> true end)
    expect(Link, :handle_json, fn @events, "request" -> {:ok, "reply"} end)
    expect(Link, :credential_active?, fn @events -> false end)

    assert {:stop, :normal, @events} = LinkSocket.handle_in({"request", opcode: :text}, @events)
    assert {:stop, :normal, @events} = LinkSocket.handle_in({"request", opcode: :binary}, @events)

    expect(Link, :close_events, fn @events -> :ok end)
    assert :ok = LinkSocket.terminate(:normal, @events)
  end

  test "forwards encodable events and protects the stream after revocation" do
    stub(Link, :credential_active?, fn @events -> true end)
    expect(Link, :event_json, fn @events, @message -> {:error, :unknown_stream} end)
    assert {:ok, @events} = LinkSocket.handle_info(@message, @events)

    expect(Link, :event_json, fn @events, @message -> {:ok, "event"} end)
    assert {:push, {:text, "event"}, @events} = LinkSocket.handle_info(@message, @events)

    expect(Link, :credential_active?, fn @events -> false end)
    assert {:stop, :normal, @events} = LinkSocket.handle_info(@message, @events)
    assert {:stop, :normal, @events} = LinkSocket.handle_info(:link_credential_revoked, @events)
  end

  test "marks the socket for closure if a watched credential is inactive when the socket starts" do
    expect(Link, :watch_credential, fn @context -> :ok end)
    expect(Link, :credential_active?, fn @context -> false end)

    assert {:ok, @context} = LinkSocket.init(@context)
    assert_received :link_credential_revoked
  end

  defp upgrade_conn(protocol) do
    request = conn(:get, "/link/websocket") |> put_private(:phoenix_endpoint, JidokaWeb.Endpoint)
    if protocol, do: put_req_header(request, "sec-websocket-protocol", protocol), else: request
  end
end
