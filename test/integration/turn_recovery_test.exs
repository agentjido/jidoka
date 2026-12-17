defmodule JidokaTest.Integration.TurnRecoveryTest do
  use ExUnit.Case,
    async: false,
    parameterize: [%{transport: :in_process}, %{transport: :websocket}]

  import JidokaTest.Integration.LinkClient, only: [request!: 4]

  alias JidokaTest.DefinitionFixtures
  alias JidokaTest.Integration.{Inference, LinkClient}

  @agent "link-recovery-agent"
  @moduletag fixture_only: true,
             model_replies: [
               {"First question", "First answer"},
               {"Second question", "Second answer"}
             ]

  setup tags do
    Jidoka.StorageCase.setup_sandbox(tags)
  end

  setup {Inference, :setup}

  setup %{inference: inference} do
    document =
      DefinitionFixtures.document(
        @agent,
        "Recovery Agent",
        %{"id" => "fixture/ai-session", "vsn" => 1},
        %{"model" => inference.model}
      )

    assert {:ok, _} = JidokaLink.agents({:create_document, document})
    :ok
  end

  test "a retry after disconnect and runtime restart keeps one Turn and one saved reply",
       %{transport: transport, inference: inference} do
    Jidoka.StorageCase.start_chat_agents!()
    options = LinkClient.connection_options(transport, client("first-client"))
    assert {:ok, first} = LinkClient.connect(options)
    {prompt, turn} = queue(first, "First question")
    assert :ok = LinkClient.close(first)

    # Leave the reply worker stopped until the new connection has subscribed.
    Jidoka.StorageCase.restart_jido!()
    assert {:ok, second} = LinkClient.connect(options)
    assert_retry(second, prompt, turn)

    assert %{"error" => %{"code" => "message_conflict"}} =
             request!(second, :command, "chat.prompt", %{prompt | "text" => "Changed"})

    subscription = subscribe(second, turn)
    assert %{"status" => "pending"} = result(second, :query, "chat.turn", turn)
    assert inference.calls.() == 0
    Jidoka.StorageCase.start_chat_replies!()
    assert_event(second, subscription, turn)
    saved = result(second, :query, "chat.turn", turn)

    assert %{"status" => "completed", "reply" => %{"text" => "First answer", "message_id" => id}} =
             saved

    assert is_binary(id) and id != ""
    assert :ok = LinkClient.close(second)

    assert {:ok, last} = LinkClient.connect(options)
    assert_retry(last, prompt, turn)
    assert ^saved = result(last, :query, "chat.turn", turn)
    assert inference.calls.() == 1
    assert :ok = LinkClient.close(last)
  end

  test "the same Agent and retry key keep both callers' work and subscriptions separate",
       %{transport: transport, inference: inference} do
    [one, two] =
      LinkClient.connection_options(transport, [client("first-client"), client("second-client")])

    assert {:ok, a} = LinkClient.connect(one)
    assert {:ok, b} = LinkClient.connect(two)
    {_, first} = queue(a, "First question")
    {_, second} = queue(b, "Second question")
    refute first["room_id"] == second["room_id"]
    refute first["turn_id"] == second["turn_id"]

    for {connection, other} <- [{a, second}, {b, first}] do
      for {kind, operation} <- [query: "chat.turn", command: "chat.cancel"] do
        assert %{"error" => %{"code" => "room_not_found"}} =
                 request!(connection, kind, operation, other)
      end

      assert %{"error" => %{"code" => "forbidden"}} =
               request!(connection, :command, "subscriptions.subscribe", watch(other))
    end

    # Keep a second subscription as a barrier. Either room can finish first.
    assert {:ok, observer} = LinkClient.connect(one)
    observed_id = subscribe(observer, first)
    first_id = subscribe(a, first)
    second_id = subscribe(b, second)

    assert %{"subscription_id" => ^first_id} =
             result(a, :command, "subscriptions.unsubscribe", %{"subscription_id" => first_id})

    Jidoka.StorageCase.start_chat_runtime!()
    assert_event(b, second_id, second)
    assert_event(observer, observed_id, first)
    assert :ok = LinkClient.close(observer)
    assert %{"reply" => %{"text" => "Second answer"}} = result(b, :query, "chat.turn", second)
    assert %{"reply" => %{"text" => "First answer"}} = result(a, :query, "chat.turn", first)
    assert {:error, :event_timeout} = LinkClient.receive_event(a, 250)
    assert inference.calls.() == 2
    assert :ok = LinkClient.close(a)
    assert :ok = LinkClient.close(b)
  end

  test "a client can reconnect and cancel an active Turn without starting another call",
       %{transport: transport} do
    owner = self()

    Mimic.stub(ReqLLM, :generate_text, fn _, _, _ ->
      send(owner, {:provider_started, self()})

      receive do
        :finish -> {:error, :unexpected_completion}
      after
        30_000 -> {:error, :cancel_timeout}
      end
    end)

    options = LinkClient.connection_options(transport, client("first-client"))
    assert {:ok, first} = LinkClient.connect(options)
    {prompt, turn} = queue(first, "First question")
    Jidoka.StorageCase.start_chat_runtime!()
    assert_receive {:provider_started, worker}, 20_000
    monitor = Process.monitor(worker)
    assert :ok = LinkClient.close(first)

    assert {:ok, second} = LinkClient.connect(options)
    assert_retry(second, prompt, turn)
    subscription = subscribe(second, turn)
    cancelled = result(second, :command, "chat.cancel", turn)
    assert %{"status" => "cancelled"} = cancelled
    assert_receive {:DOWN, ^monitor, :process, ^worker, _}, 5_000
    assert_event(second, subscription, turn)
    assert :ok = LinkClient.close(second)
    assert {:ok, last} = LinkClient.connect(options)
    assert ^cancelled = result(last, :query, "chat.turn", turn)
    refute_received {:provider_started, _}
    assert :ok = LinkClient.close(last)
  end

  test "queued cancellation is durable and replay never runs the provider",
       %{transport: transport, inference: inference} do
    options = LinkClient.connection_options(transport, client("first-client"))
    assert {:ok, connection} = LinkClient.connect(options)
    {prompt, turn} = queue(connection, "Cancel this prompt")
    subscription = subscribe(connection, turn)
    cancelled = result(connection, :command, "chat.cancel", turn)
    assert %{"status" => "cancelled"} = cancelled
    assert_event(connection, subscription, turn)
    assert :ok = LinkClient.close(connection)
    assert {:ok, reconnected} = LinkClient.connect(options)
    assert_retry(reconnected, prompt, turn)
    assert ^cancelled = result(reconnected, :query, "chat.turn", turn)
    assert ^cancelled = result(reconnected, :command, "chat.cancel", turn)

    # Drain a later prompt from this room. A replay of cancelled work would
    # either block the drain or cause another provider call.
    assert inference.calls.() == 0
    {_, later} = queue(reconnected, "Second question", "retry-2")
    later_id = subscribe(reconnected, later)
    Jidoka.StorageCase.start_chat_runtime!()
    assert_event(reconnected, later_id, later)

    assert %{"reply" => %{"text" => "Second answer"}} =
             result(reconnected, :query, "chat.turn", later)

    assert ^cancelled = result(reconnected, :query, "chat.turn", turn)
    assert inference.calls.() == 1
    assert :ok = LinkClient.close(reconnected)
  end

  defp client(id) do
    %{
      principal: {:agent, id},
      grants: MapSet.new(~w(chat.start chat.prompt chat.turn chat.cancel), &{&1, @agent})
    }
  end

  defp queue(connection, text, retry_key \\ "retry-1") do
    %{"room_id" => room} = result(connection, :command, "chat.start", %{"agent_id" => @agent})
    target = %{"agent_id" => @agent, "room_id" => room}
    prompt = Map.merge(target, %{"text" => text, "retry_key" => retry_key})
    %{"turn_id" => id} = result(connection, :command, "chat.prompt", prompt)
    {prompt, Map.put(target, "turn_id", id)}
  end

  defp assert_retry(connection, prompt, %{"turn_id" => id}) do
    assert %{"turn_id" => ^id} = result(connection, :command, "chat.prompt", prompt)
  end

  defp watch(%{"room_id" => room, "turn_id" => id}) do
    %{"event" => "chat.turn.changed", "target" => @agent, "room_id" => room, "turn_id" => id}
  end

  defp subscribe(connection, turn) do
    %{"subscription_id" => id} =
      result(connection, :command, "subscriptions.subscribe", watch(turn))

    id
  end

  defp assert_event(connection, subscription, %{"room_id" => room, "turn_id" => id}) do
    assert {:ok,
            %{
              "type" => "jidoka.link.event.chat.turn.changed",
              "data" => %{
                "agent_id" => @agent,
                "room_id" => ^room,
                "turn_id" => ^id,
                "subscription_id" => ^subscription
              }
            }} =
             LinkClient.receive_event(connection, 20_000)
  end

  defp result(connection, kind, operation, data) do
    assert %{"status" => "ok", "result" => result} = request!(connection, kind, operation, data)
    result
  end
end
