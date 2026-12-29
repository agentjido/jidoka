defmodule JidokaTest.Integration.LinkAuthTest do
  use Jidoka.StorageCase, async: false

  alias Arbor.ACP.Client
  alias JidokaTest.Integration.ACP, as: ACPFixture
  alias JidokaTest.Integration.LinkClient
  alias JidokaTest.LinkWebSocketFixture

  test "revoking an owner credential closes an idle WebSocket with a room subscription" do
    owner = create_test_owner!()
    principal = {:human, owner.id}
    scope = JidokaLink.authentication({:scope, owner})
    {:ok, %{id: room_id}} = JidokaLink.chat({:create_group, principal, "Watched room"})

    input = %{
      "label" => "Room watcher",
      "transport" => "link",
      "grants" => %{"subscriptions.subscribe" => [room_id]}
    }

    assert {:ok, credential} = JidokaLink.authentication({:issue_link_credential, scope, input})
    options = LinkWebSocketFixture.start!(credential.token)
    assert {:ok, {:websocket, socket, _id} = connection} = LinkClient.connect(options)

    assert %{"status" => "ok", "result" => %{"subscription_id" => subscription_id}} =
             LinkClient.request!(connection, :command, "subscriptions.subscribe", %{
               "event" => "chat.changed",
               "target" => room_id
             })

    assert {:ok, _message} =
             JidokaLink.chat(
               {:post, principal, room_id, %{text: "Before revoke"}, "before-revoke"}
             )

    assert {:ok, %{"data" => %{"room_id" => ^room_id, "subscription_id" => ^subscription_id}}} =
             LinkClient.receive_event(connection)

    monitor = Process.monitor(socket)
    assert :ok = JidokaLink.authentication({:revoke_link_credential, scope, credential.id})
    assert_receive {:DOWN, ^monitor, :process, ^socket, _reason}, 5_000
  end

  @tag model_replies: [{"Check the ACP connection", "The ACP connection works."}]
  test "the ACP stdio bridge prompts through a scoped Link credential", tags do
    %{url: url, token: token, agent_id: agent_id} = ACPFixture.start!(tags)

    build_lib = :jidoka |> :code.lib_dir() |> to_string() |> Path.dirname()

    code_paths =
      :code.get_path()
      |> Enum.map(&to_string/1)
      |> Enum.filter(&String.starts_with?(&1, build_lib <> "/"))
      |> Enum.reverse()
      |> Enum.flat_map(&["-pa", &1])

    # The bridge VM writes logs to the inherited stderr, which tests cannot
    # capture. Match the warning level from the test config.
    command =
      [System.find_executable("elixir"), "--erl", "+S 2:2 -logger level warning"] ++
        code_paths ++ ["-e", "if JidokaLink.ACP.run() != :ok, do: System.halt(1)"]

    client =
      start_supervised!(
        {Client,
         command: command,
         env: [
           {"JIDOKA_LINK_URL", url},
           {"JIDOKA_LINK_TOKEN", token},
           {"JIDOKA_ACP_AGENT_ID", agent_id}
         ]}
      )

    assert {:ok, %{"sessionId" => session}} = Client.new_session(client, File.cwd!())

    assert {:ok, %{result: %{"stopReason" => "end_turn"}, text: "The ACP connection works."}} =
             Client.prompt_text(client, session, "Check the ACP connection", timeout: 8_000)
  end
end
