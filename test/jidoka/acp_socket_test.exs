defmodule JidokaTest.ACPSocketTest do
  use Jidoka.StorageCase, async: false

  alias Arbor.ACP.Agent.Transport.Memory
  alias Arbor.ACP.Client
  alias JidokaLink.ACP
  alias JidokaLink.ACP.Socket
  alias JidokaTest.DefinitionFixtures
  alias JidokaTest.Integration.Inference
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
    {:ok, _inference} = Inference.setup(tags)
    start_chat_runtime!()
    owner = create_test_owner!()
    scope = JidokaLink.authentication({:scope, owner})
    agent_id = "managed-acp-fixture"

    document =
      DefinitionFixtures.document(agent_id, "ACP Fixture", %{
        "id" => "fixture/ai-session",
        "vsn" => 1
      })

    assert {:ok, _revision} = JidokaLink.agents({:create_document, document})

    input = %{
      "label" => "ACP client",
      "transport" => "link",
      "grants" => Map.new(~w(chat.start chat.prompt chat.turn), &{&1, [agent_id]})
    }

    assert {:ok, credential} = JidokaLink.authentication({:issue_link_credential, scope, input})
    {:websocket, url, token} = LinkWebSocketFixture.start!(credential.token)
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
