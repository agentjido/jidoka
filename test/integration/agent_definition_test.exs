defmodule JidokaTest.Integration.AgentDefinitionTest do
  use ExUnit.Case,
    async: false,
    parameterize: [%{transport: :in_process}, %{transport: :websocket}]

  alias JidokaTest.DefinitionFixtures
  alias JidokaTest.Integration.{Inference, LinkClient}
  alias JidokaTest.LinkWebSocketFixture

  @agent_id "integration-agent"
  @agent_name "Integration Agent"
  @prompt "Reply with exactly this word: cedar."

  setup tags do
    Jidoka.StorageCase.setup_sandbox(tags)
  end

  setup {Inference, :setup}

  @tag model_replies: [{@prompt, "cedar"}]
  test "a defined Agent answers a prompt and Link can read its saved reply", %{
    transport: transport,
    inference: inference
  } do
    operations = ~w(agents.create agents.get agents.revise chat.start chat.prompt chat.turn)

    context = %{
      principal: {:agent, "integration-client"},
      grants: MapSet.new(operations, &{&1, @agent_id})
    }

    options = connection_options(transport, context)
    assert {:ok, connection} = LinkClient.connect(options)

    signals = [
      LinkClient.signal(:command, "chat.start", %{"agent_id" => @agent_id}),
      LinkClient.signal(:command, "agents.create", %{"id" => @agent_id, "name" => @agent_name}),
      LinkClient.signal(:query, "agents.get", %{"id" => @agent_id})
    ]

    assert {:ok, [missing, created, fetched] = replies} = LinkClient.batch(connection, signals)

    assert Enum.map(replies, & &1["linkreplyto"]) == Enum.map(signals, & &1.id)
    assert %{"status" => "error", "error" => %{"code" => "agent_not_found"}} = missing["data"]

    assert %{
             "status" => "ok",
             "result" => %{
               "id" => @agent_id,
               "document" => %{"name" => @agent_name},
               "definition_version" => 1,
               "stream_version" => stream_version
             }
           } = created["data"]

    assert stream_version == 1
    assert fetched["data"] == created["data"]

    document =
      DefinitionFixtures.document(
        @agent_id,
        @agent_name,
        %{"id" => "fixture/ai-session", "vsn" => 1},
        %{"model" => inference.model}
      )

    signals = [
      LinkClient.signal(:command, "agents.revise", %{
        "id" => @agent_id,
        "document" => document,
        "expected_stream_version" => stream_version
      }),
      LinkClient.signal(:command, "chat.start", %{"agent_id" => @agent_id})
    ]

    assert {:ok, [revised, conversation]} = LinkClient.batch(connection, signals)
    assert %{"status" => "ok", "result" => %{"stream_version" => 2}} = revised["data"]
    assert %{"status" => "ok", "result" => %{"room_id" => room_id}} = conversation["data"]

    prompt =
      LinkClient.signal(:command, "chat.prompt", %{
        "agent_id" => @agent_id,
        "room_id" => room_id,
        "text" => @prompt,
        "retry_key" => "integration-prompt"
      })

    assert {:ok, [prompt_reply]} = LinkClient.batch(connection, [prompt])
    assert %{"status" => "ok", "result" => %{"turn_id" => turn_id}} = prompt_reply["data"]

    subscribe =
      LinkClient.signal(:command, "subscriptions.subscribe", %{
        "event" => "chat.turn.changed",
        "target" => @agent_id,
        "room_id" => room_id,
        "turn_id" => turn_id
      })

    assert {:ok, [subscription]} = LinkClient.batch(connection, [subscribe])

    assert %{"status" => "ok", "result" => %{"subscription_id" => subscription_id}} =
             subscription["data"]

    Jidoka.StorageCase.start_chat_runtime!()

    assert {:ok,
            %{
              "type" => "jidoka.link.event.chat.turn.changed",
              "dataschema" => "urn:jidoka:link:chat.turn.changed:1",
              "data" => %{
                "agent_id" => @agent_id,
                "room_id" => ^room_id,
                "turn_id" => ^turn_id,
                "subscription_id" => ^subscription_id
              }
            }} = LinkClient.receive_event(connection, inference.event_timeout)

    assert :ok = LinkClient.close(connection)
    assert {:ok, reconnected} = LinkClient.connect(options)

    read =
      LinkClient.signal(:query, "chat.turn", %{
        "agent_id" => @agent_id,
        "room_id" => room_id,
        "turn_id" => turn_id
      })

    assert {:ok, [turn]} = LinkClient.batch(reconnected, [read])

    assert %{
             "status" => "ok",
             "result" => %{
               "turn_id" => ^turn_id,
               "status" => "completed",
               "reply" => %{"text" => reply_text, "message_id" => message_id}
             }
           } = turn["data"]

    assert reply_text =~ ~r/\bcedar\b/i
    assert is_binary(message_id) and message_id != ""
    assert :ok = LinkClient.close(reconnected)
  end

  defp connection_options(:in_process, context), do: {:in_process, context}
  defp connection_options(:websocket, context), do: LinkWebSocketFixture.start!(context)
end
