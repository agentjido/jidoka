defmodule Jidoka.AgentChatContextTest do
  use Jidoka.StorageCase, async: false

  import Mimic

  alias Jido.AI.Thread.Projection
  alias Jidoka.{Chat, Runtime}
  alias Jidoka.Runtime.ChatReplies
  alias JidokaTest.DefinitionFixtures

  @agent "chat-context-agent"
  @owner {:human, "chat-context-owner"}

  setup do
    start_supervised!(Jidoka.Jido)
    Mimic.set_mimic_global()

    document =
      DefinitionFixtures.document(@agent, "Chat context Agent", %{
        "id" => "fixture/ai-session",
        "vsn" => 1
      })

    assert {:ok, _agent} = Jidoka.create_agent(document)
    assert {:ok, %{id: room}} = Jidoka.open_agent_chat(@owner, @agent)
    %{room: room}
  end

  @tag timeout: 180_000
  test "a long private Chat keeps its transcript as its model context and Session change",
       %{room: room} do
    capture_model_requests(fn model, context, _messages ->
      reply(model, context)
    end)

    first_note = "Keep this decision: use cobalt."
    omitted_note = "An old detail: use the spare key."
    padding = String.duplicate(" Extra background.", 66)
    second_message = padding <> " " <> omitted_note

    turns =
      for index <- 1..32 do
        text =
          case index do
            1 -> first_note <> padding
            2 -> second_message
            _ -> "Turn #{index}." <> padding
          end

        {turn, session, messages, packet} = run_turn(room, text, "turn-#{index}")
        assert packet["trigger"]["text"] == text
        assert {:ok, %{status: :completed}} = Jidoka.get_chat_turn(@owner, room, @agent, turn)
        %{session: session, messages: messages, packet: packet}
      end

    assert [%{session: initial, packet: %{"history" => [], "summary" => nil}} | _] = turns
    before_rollover = Enum.at(turns, 2)
    assert before_rollover.session == initial
    assert Enum.any?(before_rollover.packet["history"], & &1["truncated?"])
    refute Jason.encode!(before_rollover.packet) =~ omitted_note
    assert Enum.any?(before_rollover.messages, fn {_role, text} -> text =~ omitted_note end)

    assert {previous, current} =
             turns
             |> Enum.chunk_every(2, 1, :discard)
             |> Enum.find_value(fn [previous, current] ->
               if current.session != previous.session and current.packet["summary"],
                 do: {previous, current}
             end)

    assert {:ok, %{status: :closed} = closed} = Runtime.get_session(previous.session)
    assert {:ok, next} = Runtime.get_session(current.session)
    assert next.metadata["previous_session_id"] == closed.id
    assert next.metadata["chat_room_id"] == room

    # The new Session starts from the current room packet, without old Session messages.
    assert [{:user, model_input}] = Enum.reject(current.messages, &match?({:system, _}, &1))
    assert %{"summary" => summary, "history" => history, "omitted?" => true} = current.packet
    assert summary["revision"] >= 1

    assert byte_size(summary["text"]) + Enum.sum(Enum.map(history, &byte_size(&1["text"]))) <=
             4_000

    assert Enum.any?(history, &(&1["id"] == previous.packet["trigger"]["id"]))
    assert summary["text"] =~ first_note
    assert model_input =~ first_note
    refute model_input =~ omitted_note
    assert Enum.at(turns, 1).packet["trigger"]["id"] in summary["sources"]["message_ids"]

    # Jido can independently select a smaller model request from that same saved Thread.
    assert {:ok, projection} = Projection.context(closed, %{max_messages: 2})
    assert projection.dropped_messages > 0
    assert [%{role: :user}, %{role: :assistant}] = ReqLLM.Context.to_list(projection.context)

    # Both old messages are still available in full, including the omitted detail.
    assert {:ok, %{next: cursor}} = Jidoka.read_chat_history(@owner, room, {:room, []})
    assert is_binary(cursor)

    assert {:ok, %{messages: [first, _, second | _], next: nil}} =
             Jidoka.read_chat_history(@owner, room, {:room, [before: cursor, limit: 50]})

    assert first.text == first_note <> padding
    assert second.text == second_message
    assert {:ok, %{id: ^room}} = Jidoka.open_agent_chat(@owner, @agent)

    assert {:ok, %{id: fresh}} = Jidoka.start_chat_conversation(@owner, @agent, "separate-chat")
    assert fresh != room
    {_turn, session, messages, packet} = run_turn(fresh, "New subject", "first-in-new-chat")
    assert %{"room_id" => ^fresh, "history" => [], "summary" => nil, "omitted?" => false} = packet
    refute Enum.any?(messages, fn {_role, text} -> text =~ first_note end)
    assert {:ok, %{metadata: %{"previous_session_id" => nil}}} = Runtime.get_session(session)
  end

  test "a provider context rejection leaves the DM intact and later turns can succeed",
       %{room: room} do
    capture_model_requests(fn model, context, messages ->
      bytes = Enum.sum(Enum.map(messages, fn {_role, text} -> byte_size(text) end))

      if bytes > 5_000 do
        {:error,
         %ReqLLM.Error.API.Request{
           status: 400,
           reason: "context_length_exceeded",
           response_body: %{"error" => %{"code" => "context_length_exceeded"}}
         }}
      else
        reply(model, context)
      end
    end)

    oversized = String.duplicate("Long text. ", 600)
    {rejected, _session, _messages, packet} = run_turn(room, oversized, "rejected")
    assert packet["trigger"]["truncated?"]
    assert byte_size(packet["trigger"]["text"]) == 4_000
    assert {:ok, %{status: :failed}} = Jidoka.get_chat_turn(@owner, room, @agent, rejected)

    assert {:ok, %{messages: [%{text: ^oversized}]}} =
             Jidoka.read_chat_history(@owner, room, {:room, []})

    {follow_up, _session, _messages, packet} = run_turn(room, "Shorter follow-up", "recovered")
    assert [%{"truncated?" => true}] = packet["history"]
    assert {:ok, %{status: :completed}} = Jidoka.get_chat_turn(@owner, room, @agent, follow_up)
  end

  defp run_turn(room, text, key) do
    assert {:ok, %{id: trigger}} =
             Jidoka.post_chat_message(@owner, room, text, idempotency_key: key)

    assert {:ok, %{id: turn, trigger_id: ^trigger}} = Chat.reply_work(:next)
    assert :processed = ChatReplies.process_next()
    assert :processed = ChatReplies.process_next()
    assert_receive {:model_request, messages}, 5_000
    assert {:ok, %{session_id: session, status: :done}} = Chat.reply_work({:get, turn})

    assert {:user, input} = List.last(messages)
    [_instructions, json] = String.split(input, "\n", parts: 2)
    assert %{"trigger" => %{"id" => ^trigger}} = packet = Jason.decode!(json)
    {turn, session, messages, packet}
  end

  defp capture_model_requests(result) do
    test = self()

    stub(ReqLLM, :generate_text, fn model, context, _opts ->
      messages =
        for %{role: role, content: content} <- ReqLLM.Context.to_list(context) do
          {role, Enum.map_join(content, & &1.text)}
        end

      send(test, {:model_request, messages})
      result.(model, context, messages)
    end)
  end

  defp reply(model, context) do
    {:ok,
     %ReqLLM.Response{
       id: Jido.Id.uuid7(),
       model: model,
       context: context,
       finish_reason: :stop,
       message: ReqLLM.Context.assistant("Received.")
     }}
  end
end
