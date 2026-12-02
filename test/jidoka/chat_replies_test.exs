defmodule Jidoka.ChatRepliesTest do
  use Jidoka.StorageCase, async: false

  import Mimic

  alias Jidoka.{Chat, Runtime}
  alias Jidoka.Runtime.ChatReplies

  @agent "chat-helper"
  @human {:human, "chat-owner"}

  test "publishes one reply and keeps room and thread Sessions separate" do
    start_supervised!(Jidoka.Jido)
    Mimic.set_mimic_global()

    stub_reply("A retained answer")

    document =
      JidokaTest.DefinitionFixtures.document(@agent, "Chat helper", %{
        "id" => "fixture/ai-session",
        "vsn" => 1
      })

    assert {:ok, _agent} = Jidoka.create_agent(document)
    assert {:ok, room} = Jidoka.open_chat_dm(@human, [@human, {:agent, @agent}])
    assert {:ok, root} = Jidoka.post_chat_message(@human, room.id, "Question")
    assert {:ok, %{id: first_id}} = Chat.reply_work(:next)

    session_id = "chat-session:" <> first_id
    assert {:ok, prepared} = Chat.reply_work({:prepare, first_id, session_id, nil})
    assert {:ok, _activation} = Runtime.activate_agent(@agent, definition_version: 1)
    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, @agent)
    session = Jido.Session.new(id: session_id)

    signal =
      Jido.Signal.new!(
        "jido.ai.request",
        %{input: Jason.encode!(prepared.context["packet"]), stream: false},
        id: first_id,
        source: "/jidoka/chat"
      )

    pending =
      Jido.submit(Jidoka.Jido, address, signal,
        turn_id: first_id,
        result_handoff: true,
        context: %{jido_ai_session: Jido.Session.encode(session)}
      )

    assert {:ok, %{status: :committed}} = Jido.AgentServer.await(pending, 5_000)
    assert {:error, :session_not_found} = Runtime.get_session(session_id)
    assert :ok = stop_supervised(Jidoka.Jido)
    start_supervised!(Jidoka.Jido)

    assert :processed = ChatReplies.process_next()

    assert {:ok, %{status: :published, session_id: ^session_id}} =
             Chat.reply_work({:get, first_id})

    assert :ok = stop_supervised(Jidoka.Jido)
    start_supervised!(Jidoka.Jido)
    assert :processed = ChatReplies.process_next()
    assert :idle = ChatReplies.process_next()

    assert {:ok, %{messages: [%{text: "A retained answer"}]}} =
             Jidoka.read_chat_history(@human, room.id, {:thread, root.id, []})

    assert {:ok, _trigger} =
             Jidoka.post_chat_message(@human, room.id, %{text: "Follow-up", thread_id: root.id})

    assert {:ok, %{id: second_id}} = Chat.reply_work(:next)
    assert :processed = ChatReplies.process_next()
    assert :processed = ChatReplies.process_next()
    assert :idle = ChatReplies.process_next()

    assert {:ok, %{status: :done, session_id: thread_session_id}} =
             Chat.reply_work({:get, second_id})

    assert session_id != thread_session_id
    assert {:ok, %{metadata: %{"chat_scope" => "timeline"}}} = Runtime.get_session(session_id)

    assert {:ok, %{metadata: %{"chat_scope" => "thread:" <> _}}} =
             Runtime.get_session(thread_session_id)

    other = {:human, "second-owner"}
    assert {:ok, other_room} = Jidoka.open_chat_dm(other, [other, {:agent, @agent}])
    assert {:ok, _trigger} = Jidoka.post_chat_message(other, other_room.id, "Other room")
    assert {:ok, %{id: other_id}} = Chat.reply_work(:next)
    assert :processed = ChatReplies.process_next()
    assert :processed = ChatReplies.process_next()
    assert {:ok, %{session_id: other_session_id}} = Chat.reply_work({:get, other_id})
    assert other_session_id != session_id

    assert {:ok, %{metadata: %{"chat_room_id" => room_id}}} =
             Runtime.get_session(other_session_id)

    assert room_id == other_room.id
  end

  test "a post wakes the idle worker and a restart recovers a deferred prompt" do
    Mimic.set_mimic_global()
    stub_reply("Reply ready.")
    start_supervised!(Jidoka.Jido)

    document =
      JidokaTest.DefinitionFixtures.document(@agent, "Chat helper", %{
        "id" => "fixture/ai-session",
        "vsn" => 1
      })

    assert {:ok, _agent} = Jidoka.create_agent(document)
    assert {:ok, %{id: room}} = Jidoka.open_chat_dm(@human, [@human, {:agent, @agent}])
    assert :ok = Jidoka.subscribe_chat(@human, room)
    assert :ok = Chat.subscribe_reply_work()

    child = Runtime.chat_reply_child()
    worker = start_supervised!(child)
    {timer, _token, 60_000} = :sys.get_state(worker)
    remaining = Process.read_timer(timer)
    assert is_integer(remaining) and remaining > 30_000

    assert {:ok, root} =
             Jidoka.post_chat_message(@human, room, "First", idempotency_key: "first")

    assert_receive :chat_reply_work_available
    assert_receive {:chat_changed, ^room}
    assert_receive {:chat_changed, ^room}, 5_000

    assert {:ok, %{messages: [%{text: "Reply ready."}]}} =
             Jidoka.read_chat_history(@human, room, {:thread, root.id, []})

    assert {:ok, %{id: root_id}} =
             Jidoka.post_chat_message(@human, room, "First", idempotency_key: "first")

    assert root_id == root.id
    refute_receive :chat_reply_work_available, 0

    assert :ok = stop_supervised(ChatReplies)
    assert {:ok, %{id: conversation}} = Jidoka.start_chat_conversation(@human, @agent)
    assert {:ok, turn} = Jidoka.prompt_chat(@human, conversation, @agent, "Next", "next")
    assert_receive :chat_reply_work_available
    assert {:ok, queued} = Chat.reply_work({:get, turn})
    assert {:ok, _deferred} = Chat.reply_work({:defer, queued})
    assert :ok = Jidoka.subscribe_chat_turn(@human, conversation, @agent, turn)

    start_supervised!(child)
    assert_receive {:chat_turn_changed, ^conversation, @agent, ^turn}, 5_000

    assert {:ok, %{status: :completed, reply: %{text: "Reply ready."}}} =
             Jidoka.get_chat_turn(@human, conversation, @agent, turn)
  end

  test "cancels queued work after membership removal" do
    assert {:ok, room} = Jidoka.create_chat_group(@human, [{:agent, @agent}])

    assert {:ok, _trigger} =
             Jidoka.post_chat_message(@human, room.id, %{
               text: "Question",
               mentions: [{:agent, @agent}]
             })

    assert {:ok, %{id: work_id}} = Chat.reply_work(:next)
    assert {:ok, _room} = Jidoka.remove_chat_member(@human, room.id, {:agent, @agent})
    assert :processed = ChatReplies.process_next()
    assert :processed = ChatReplies.process_next()

    assert {:ok, %{status: :done, failure: "membership_removed"}} =
             Chat.reply_work({:get, work_id})

    assert {:ok, [_trigger]} = Jidoka.list_chat_messages(@human, room.id)
  end

  test "compacts old source messages before preparing an Agent turn" do
    assert {:ok, room} = Jidoka.create_chat_group(@human, [{:agent, @agent}])

    source_ids =
      for index <- 1..20 do
        assert {:ok, message} = Jidoka.post_chat_message(@human, room.id, "Earlier note #{index}")
        message.id
      end

    assert {:ok, _trigger} =
             Jidoka.post_chat_message(@human, room.id, %{
               text: "What did we decide?",
               mentions: [{:agent, @agent}]
             })

    assert {:ok, %{id: id}} = Chat.reply_work(:next)
    assert {:ok, work} = Chat.reply_work({:prepare, id, "test-session", nil})

    assert %{"revision" => 1, "sources" => %{"message_ids" => ^source_ids}} =
             get_in(work.context, ["packet", "summary"])
  end

  test "allows an explicit Agent mention and suppresses reply loops" do
    receiver = "another-agent"
    assert {:ok, room} = Jidoka.create_chat_group(@human, [{:agent, @agent}, {:agent, receiver}])

    action = Jidoka.Agents.Actions.PostChatMessage

    params = %{
      room_id: room.id,
      text: "Can you check this?",
      mention_agent_ids: [receiver],
      idempotency_key: "automatic"
    }

    assert {:ok, _message} =
             Jido.Exec.run(action, params, %{agent_id: @agent, jidoka_chat_automatic_reply: true})

    assert {:ok, nil} = Chat.reply_work(:next)

    assert {:ok, _message} =
             Jido.Exec.run(action, %{params | idempotency_key: "explicit"}, %{agent_id: @agent})

    assert {:ok, %{agent_id: ^receiver}} = Chat.reply_work(:next)
  end

  test "returns an asked Agent's answer to the Agent that asked, once" do
    receiver = "another-agent"
    assert {:ok, room} = Jidoka.create_chat_group(@human, [{:agent, @agent}, {:agent, receiver}])

    assert {:ok, _request} =
             Jido.Exec.run(
               Jidoka.Agents.Actions.PostChatMessage,
               %{
                 room_id: room.id,
                 text: "Can you check this?",
                 mention_agent_ids: [receiver],
                 idempotency_key: "ask"
               },
               %{agent_id: @agent}
             )

    assert {:ok, %{id: asked, agent_id: ^receiver}} = Chat.reply_work(:next)
    assert {:ok, prepared} = Chat.reply_work({:prepare, asked, "chat-session:" <> asked, nil})
    assert {:ok, %{failure: nil}} = Chat.reply_work({:publish, prepared, {:ok, "Checked."}})
    assert {:ok, _done} = Chat.reply_work({:complete, prepared})

    # The answer starts one Turn for the Agent that asked.
    assert {:ok, %{id: returned, agent_id: @agent}} = Chat.reply_work(:next)

    assert {:ok, prepared} =
             Chat.reply_work({:prepare, returned, "chat-session:" <> returned, nil})

    assert {:ok, %{failure: nil}} = Chat.reply_work({:publish, prepared, {:ok, "Thanks."}})
    assert {:ok, _done} = Chat.reply_work({:complete, prepared})

    # Its automatic reply does not go back to the other Agent.
    assert {:ok, nil} = Chat.reply_work(:next)
  end

  defp stub_reply(text) do
    stub(ReqLLM, :generate_text, fn model, context, _options ->
      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant(text)
       }}
    end)
  end
end
