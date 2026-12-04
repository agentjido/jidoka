defmodule JidokaTest.ACPSocketTest do
  use Jidoka.StorageCase, async: false

  alias Arbor.ACP.Agent.Transport.Memory
  alias Arbor.ACP.Client
  alias JidokaLink.ACP
  alias JidokaLink.ACP.Socket
  alias JidokaTest.Integration.ACP, as: ACPFixture
  alias JidokaTest.LinkWebSocketFixture

  test "the ACP bridge distinguishes rejected credentials from invalid addresses" do
    token = String.duplicate("x", 32)
    {:websocket, url, ^token} = LinkWebSocketFixture.start!(token)

    assert {:error, :link_credential_rejected} = Socket.start_link(url, token)

    assert {:error, :invalid_link_url} =
             Socket.start_link("ws://example.test/link/websocket", token)

    assert {:error, :missing_link_url_or_token} = Socket.start_link(url, nil)
  end

  @tag model_replies: [{"Check the ACP connection", "The ACP connection works."}]
  test "the ACP bridge delivers a reply over an authenticated Link socket", tags do
    %{url: url, token: token, agent_id: agent_id} = ACPFixture.start!(tags)
    client = start_acp_client(url, token, agent_id)

    assert {:ok, %{"sessionId" => session}} = Client.new_session(client, File.cwd!())

    assert {:ok, %{result: %{"stopReason" => "end_turn"}, text: "The ACP connection works."}} =
             Client.prompt_text(client, session, "Check the ACP connection", timeout: 8_000)
  end

  defp start_acp_client(url, token, agent_id) do
    socket =
      start_supervised!(%{id: Socket, start: {Socket, :start_link, [url, token]}})

    transport = start_supervised!({Memory, []})
    tasks = start_supervised!(Task.Supervisor)

    start_supervised!(
      {ACP,
       agent_id: agent_id,
       request: &Socket.request(socket, &1),
       events: &Socket.with_events(socket, &1, &2),
       tasks: tasks,
       transport: {:memory, transport}}
    )

    start_supervised!({Client, transport_mod: Memory, peer: transport, role: :client})
  end
end
