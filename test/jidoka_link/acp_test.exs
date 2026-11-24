defmodule JidokaLinkTest.ACPTest do
  use Jidoka.StorageCase, async: false

  alias Arbor.ACP.Agent.Transport.Memory
  alias Arbor.ACP.Client
  alias JidokaLink.ACP
  alias JidokaTest.DefinitionFixtures

  @agent "acp-test-agent"

  setup do
    document =
      DefinitionFixtures.document(@agent, "ACP Test Agent", %{
        "id" => "fixture/ai-session",
        "vsn" => 1
      })

    assert {:ok, _revision} = JidokaLink.agents({:create_document, document})

    context = %{
      principal: {:agent, "acp-client"},
      grants: MapSet.new(~w(chat.start chat.prompt chat.turn chat.cancel), &{&1, @agent})
    }

    test = self()

    request = fn signal ->
      result = JidokaLink.handle(context, signal)

      if signal.type == "jidoka.link.command.chat.prompt" do
        send(test, {:prompt_queued, result})
      end

      result
    end

    events = fn _turn, wait ->
      {:ok, connection} = JidokaLink.open_events(context)
      stream = connection.event_stream

      request = fn signal ->
        result = JidokaLink.handle(connection, signal)

        with "jidoka.link.query.chat.turn" <- signal.type,
             {:ok, %{data: %{"result" => %{"status" => status}}}} <- result do
          send(test, {:turn_read, status})
        end

        result
      end

      try do
        wait.(request, stream, stream)
      after
        JidokaLink.close_events(connection)
      end
    end

    memory = start_supervised!({Memory, []})
    tasks = start_supervised!(Task.Supervisor)

    start_supervised!(
      {ACP,
       agent_id: @agent,
       request: request,
       events: events,
       tasks: tasks,
       transport: {:memory, memory}}
    )

    client = start_supervised!({Client, transport_mod: Memory, peer: memory, role: :client})
    assert {:ok, %{"protocolVersion" => 1}} = Client.initialize_result(client)
    assert {:ok, %{"sessionId" => session}} = Client.new_session(client, File.cwd!())

    %{client: client, session: session, tasks: tasks, context: context}
  end

  test "cancels a prompt and confirms the outcome saved in Link", setup do
    %{client: client, session: session, tasks: tasks, context: context} = setup

    prompt =
      Task.Supervisor.async_nolink(tasks, fn ->
        Client.prompt(client, session, "Cancel this turn", timeout: 5_000)
      end)

    assert_receive {:prompt_queued, {:ok, %{data: %{"result" => %{"turn_id" => turn}}}}}, 2_000
    assert_receive {:turn_read, "pending"}, 2_000
    assert :ok = Client.cancel(client, session)
    assert {:ok, %{"stopReason" => "cancelled"}} = Task.await(prompt)
    assert_received {:turn_read, "cancelled"}
    refute_received {:turn_read, _status}

    assert {:ok, %{"turn_id" => ^turn, "status" => "cancelled"}} =
             JidokaLink.chat(context, {:turn, @agent, session, turn})
  end

  test "sends the saved text in an ACP session update", %{client: client, session: session} do
    Mimic.set_mimic_global()

    Mimic.stub(ReqLLM, :generate_text, fn model, context, _options ->
      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant("A saved ACP reply")
       }}
    end)

    start_chat_runtime!()

    assert {:ok, %{result: %{"stopReason" => "end_turn"}, text: "A saved ACP reply"}} =
             Client.prompt_text(client, session, "Please reply", timeout: 5_000)
  end
end
