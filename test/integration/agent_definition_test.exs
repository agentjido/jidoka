defmodule JidokaTest.Integration.AgentDefinitionTest do
  use ExUnit.Case, async: false

  alias JidokaTest.DefinitionFixtures
  alias JidokaTest.Integration.LinkClient

  @agent_id "integration-agent"
  @agent_name "Integration Agent"
  @prompt "What is the fixture word?"
  @reply "The fixture word is cedar."

  setup tags do
    Jidoka.StorageCase.setup_sandbox(tags)
  end

  test "a defined Agent answers a prompt and Link can read its saved reply" do
    operations = ~w(agents.create agents.get agents.revise chat.start chat.prompt chat.turn)

    context = %{
      principal: {:agent, "integration-client"},
      grants: MapSet.new(operations, &{&1, @agent_id})
    }

    signals = [
      LinkClient.signal(:command, "chat.start", %{"agent_id" => @agent_id}),
      LinkClient.signal(:command, "agents.create", %{"id" => @agent_id, "name" => @agent_name}),
      LinkClient.signal(:query, "agents.get", %{"id" => @agent_id})
    ]

    assert {:ok, [missing, created, fetched] = replies} = LinkClient.batch(context, signals)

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
      DefinitionFixtures.document(@agent_id, @agent_name, %{
        "id" => "fixture/ai-session",
        "vsn" => 1
      })

    signals = [
      LinkClient.signal(:command, "agents.revise", %{
        "id" => @agent_id,
        "document" => document,
        "expected_stream_version" => stream_version
      }),
      LinkClient.signal(:command, "chat.start", %{"agent_id" => @agent_id})
    ]

    assert {:ok, [revised, conversation]} = LinkClient.batch(context, signals)
    assert %{"status" => "ok", "result" => %{"stream_version" => 2}} = revised["data"]
    assert %{"status" => "ok", "result" => %{"room_id" => room_id}} = conversation["data"]

    assert {:ok, connection} = LinkClient.open_events(context)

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

    stub_model()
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
            }} = LinkClient.receive_event(connection)

    assert :ok = LinkClient.close_events(connection)

    read =
      LinkClient.signal(:query, "chat.turn", %{
        "agent_id" => @agent_id,
        "room_id" => room_id,
        "turn_id" => turn_id
      })

    assert {:ok, [turn]} = LinkClient.batch(context, [read])

    assert %{
             "status" => "ok",
             "result" => %{
               "turn_id" => ^turn_id,
               "status" => "completed",
               "reply" => %{"text" => @reply, "message_id" => message_id}
             }
           } = turn["data"]

    assert is_binary(message_id) and message_id != ""
  end

  defp stub_model do
    Mimic.set_mimic_global()

    Mimic.stub(ReqLLM, :generate_text, fn model, context, _options ->
      prompt_parts =
        for %{role: :user, content: parts} <- ReqLLM.Context.to_list(context),
            %{type: :text, text: text} when is_binary(text) <- parts,
            do: text

      if Enum.any?(prompt_parts, &String.contains?(&1, @prompt)) do
        {:ok,
         %ReqLLM.Response{
           id: Jido.Id.uuid7(),
           model: model,
           context: context,
           finish_reason: :stop,
           message: ReqLLM.Context.assistant(@reply)
         }}
      else
        {:error, :unexpected_fixture_prompt}
      end
    end)
  end
end
