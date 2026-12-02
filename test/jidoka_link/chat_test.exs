defmodule JidokaLinkTest.ChatTest do
  use Jidoka.StorageCase, async: false

  import ExUnit.CaptureLog

  alias Jido.Signal
  alias JidokaTest.DefinitionFixtures

  @actor {:agent, "link-chat-client"}
  @agent "link-chat-agent"

  setup do
    document =
      DefinitionFixtures.document(@agent, "Link Chat Agent", %{
        "id" => "fixture/ai-session",
        "vsn" => 1
      })

    assert {:ok, _revision} = JidokaLink.agents({:create_document, document})
    :ok
  end

  test "a local Agent DM uses one room and requires a saved Agent" do
    caller = {:human, Ash.UUID.generate()}

    assert {:error, :agent_not_found} =
             JidokaLink.chat({:open_agent_dm, caller, "missing-agent"})

    assert {:ok, %{rooms: [], next: nil}} = JidokaLink.chat({:list, caller, []})

    assert {:ok, %{kind: :dm, id: id, direct_agent_id: @agent}} =
             JidokaLink.chat({:open_agent_dm, caller, @agent})

    assert {:ok, %{id: ^id}} = JidokaLink.chat({:open_agent_dm, caller, @agent})
    assert {:ok, %{rooms: [%{id: ^id}], next: nil}} = JidokaLink.chat({:list, caller, []})
  end

  test "a retried prompt has one turn and the reply survives reconnect" do
    Mimic.set_mimic_global()

    Mimic.stub(ReqLLM, :generate_text, fn model, context, _options ->
      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant("The saved reply")
       }}
    end)

    assert {:ok, connection} = JidokaLink.open_events(context())

    assert %{"room_id" => room_id} =
             result(connection, "command", "start", %{"agent_id" => @agent})

    target = %{"room_id" => room_id, "agent_id" => @agent}
    prompt = Map.merge(target, %{"text" => "One question", "retry_key" => "prompt-1"})

    assert %{"turn_id" => turn_id} = result(connection, "command", "prompt", prompt)
    assert %{"turn_id" => ^turn_id} = result(connection, "command", "prompt", prompt)

    assert %{"status" => "error", "error" => %{"code" => "message_conflict"}} =
             request(connection, "command", "prompt", %{prompt | "text" => "Different question"})

    read = Map.put(target, "turn_id", turn_id)

    assert %{"turn_id" => ^turn_id, "status" => "pending"} =
             result(connection, "query", "turn", read)

    assert :ok = JidokaLink.close_events(connection)

    assert :ok = JidokaLink.chat({:subscribe, @actor, room_id})
    start_chat_runtime!()
    assert_receive {:chat_changed, ^room_id}, 5_000

    assert {:ok, reconnected} = JidokaLink.open_events(context())
    assert reconnected.event_stream != connection.event_stream

    assert %{
             "turn_id" => ^turn_id,
             "status" => "completed",
             "reply" => %{"text" => "The saved reply", "message_id" => message_id}
           } = result(reconnected, "query", "turn", read)

    assert %{"turn_id" => ^turn_id} = result(reconnected, "command", "prompt", prompt)

    assert {:ok, %{"reply" => %{"message_id" => ^message_id}}} =
             JidokaLink.chat(reconnected, {:turn, @agent, room_id, turn_id})

    assert {:ok, %{messages: [%{text: "One question"}]}} =
             JidokaLink.chat({:history, @actor, room_id, {:timeline, []}})

    assert :ok = JidokaLink.close_events(reconnected)
  end

  test "start opens the one direct message and turn access requires the owner and target" do
    granted = context()
    assert %{"room_id" => first} = result(granted, "command", "start", %{"agent_id" => @agent})
    assert {:ok, %{"room_id" => second}} = JidokaLink.chat(granted, {:start, @agent})
    assert first == second

    assert %{"status" => "error", "error" => %{"code" => "forbidden"}} =
             request(%{granted | grants: MapSet.new()}, "command", "start", %{
               "agent_id" => @agent
             })

    prompt = %{
      "agent_id" => @agent,
      "room_id" => first,
      "text" => "Check",
      "retry_key" => "check"
    }

    assert %{"turn_id" => turn_id} = result(granted, "command", "prompt", prompt)
    read = %{"agent_id" => @agent, "room_id" => first, "turn_id" => turn_id}

    assert %{"status" => "error", "error" => %{"code" => "room_not_found"}} =
             request(%{granted | principal: {:agent, @agent}}, "query", "turn", read)

    assert %{"status" => "error", "error" => %{"code" => "turn_not_found"}} =
             request(granted, "query", "turn", %{read | "turn_id" => "reply_missing"})

    wrong_target = %{granted | grants: MapSet.put(granted.grants, {"chat.prompt", "other-agent"})}

    assert %{"status" => "error", "error" => %{"code" => "room_not_found"}} =
             request(wrong_target, "command", "prompt", %{prompt | "agent_id" => "other-agent"})
  end

  test "a queued cancellation emits a Signal through middleware and survives reconnect" do
    assert {:ok, connection} = JidokaLink.open_events(context())
    turn = queue_turn(connection)
    %{"room_id" => room, "turn_id" => id} = turn
    stream = connection.event_stream
    expected = %{"turn_id" => id, "status" => "cancelled"}
    assert %{"result" => %{"subscription_id" => subscription}} = subscribe(connection, turn)

    level = Logger.level()
    Logger.configure(level: :debug)

    logs =
      try do
        capture_log(fn ->
          assert ^expected = result(connection, "command", "cancel", turn)

          assert_receive {:jidoka_link_event, ^stream,
                          %Signal{
                            type: "jidoka.link.event.chat.turn.changed",
                            dataschema: "urn:jidoka:link:chat.turn.changed:1",
                            data: %{
                              "room_id" => ^room,
                              "agent_id" => @agent,
                              "turn_id" => ^id,
                              "subscription_id" => ^subscription
                            }
                          }} = event

          assert {:ok, json} = JidokaLink.event_json(connection, event)

          assert {:ok, %Signal{type: "jidoka.link.event.chat.turn.changed"}} =
                   Signal.Codec.deserialize(json)
        end)
      after
        Logger.configure(level: level)
      end

    assert logs =~ ~s(JidokaLink outbound type="jidoka.link.event.chat.turn.changed")
    assert ^expected = result(connection, "command", "cancel", turn)
    refute_receive {:jidoka_link_event, ^stream, _event}
    assert :ok = JidokaLink.close_events(connection)

    assert {:ok, reconnected} = JidokaLink.open_events(context())
    assert ^expected = result(reconnected, "query", "turn", turn)
    assert ^expected = result(reconnected, "command", "cancel", turn)
    assert :ok = JidokaLink.close_events(reconnected)
  end

  test "a turn subscription requires its read grant and an owned conversation" do
    context = context()
    turn = queue_turn(context)

    no_read_grant = %{
      context
      | grants: MapSet.new([{"subscriptions.subscribe", turn["room_id"]}])
    }

    assert {:ok, no_read} = JidokaLink.open_events(no_read_grant)

    assert %{"error" => %{"code" => "forbidden"}} = subscribe(no_read, turn)
    assert :ok = JidokaLink.close_events(no_read)

    assert {:ok, other} =
             JidokaLink.open_events(%{context | principal: {:agent, "another-caller"}})

    assert %{"error" => %{"code" => "forbidden"}} = subscribe(other, turn)
    assert :ok = JidokaLink.close_events(other)
  end

  test "cancels an active turn and reads the saved outcome after reconnect" do
    test = self()
    Mimic.set_mimic_global()

    Mimic.stub(ReqLLM, :generate_text, fn _model, _context, _options ->
      send(test, {:model_started, self()})

      receive do
        :finish -> {:error, :unexpected_completion}
      end
    end)

    assert {:ok, connection} = JidokaLink.open_events(context())
    turn = queue_turn(connection)
    stream = connection.event_stream
    assert %{"result" => %{"subscription_id" => subscription}} = subscribe(connection, turn)
    start_chat_runtime!()
    assert_receive {:model_started, worker}, 5_000
    monitor = Process.monitor(worker)

    expected = %{"turn_id" => turn["turn_id"], "status" => "cancelled"}
    assert ^expected = result(connection, "command", "cancel", turn)
    assert_receive {:DOWN, ^monitor, :process, ^worker, _reason}, 5_000

    assert_receive {:jidoka_link_event, ^stream,
                    %Signal{
                      type: "jidoka.link.event.chat.turn.changed",
                      data: %{"subscription_id" => ^subscription}
                    }},
                   5_000

    assert :ok = JidokaLink.close_events(connection)

    assert {:ok, reconnected} = JidokaLink.open_events(context())
    assert ^expected = result(reconnected, "query", "turn", turn)
    assert :ok = JidokaLink.close_events(reconnected)
  end

  defp subscribe(context, %{"agent_id" => agent, "room_id" => room, "turn_id" => id}) do
    signal_request(context, "command", "subscriptions.subscribe", %{
      "event" => "chat.turn.changed",
      "target" => agent,
      "room_id" => room,
      "turn_id" => id
    })
  end

  defp queue_turn(context) do
    assert %{"room_id" => room} = result(context, "command", "start", %{"agent_id" => @agent})
    target = %{"room_id" => room, "agent_id" => @agent}
    prompt = Map.merge(target, %{"text" => "Please check", "retry_key" => "cancel-test"})
    assert %{"turn_id" => turn} = result(context, "command", "prompt", prompt)
    Map.put(target, "turn_id", turn)
  end

  defp context do
    %{
      principal: @actor,
      grants: MapSet.new(~w(chat.start chat.prompt chat.turn chat.cancel), &{&1, @agent})
    }
  end

  defp result(context, kind, operation, data) do
    assert %{"status" => "ok", "result" => result} = request(context, kind, operation, data)
    result
  end

  defp request(context, kind, operation, data),
    do: signal_request(context, kind, "chat.#{operation}", data)

  defp signal_request(context, kind, operation, data) do
    signal =
      Signal.new!("jidoka.link.#{kind}.#{operation}", data,
        source: "/tests/chat",
        dataschema: "urn:jidoka:link:#{operation}:1"
      )

    assert {:ok, json} = Signal.Codec.serialize(signal)
    assert {:ok, json} = JidokaLink.handle_json(context, json)

    assert {:ok, %Signal{data: reply, extensions: %{"linkreplyto" => id}}} =
             Signal.Codec.deserialize(json)

    assert id == signal.id
    reply
  end
end
