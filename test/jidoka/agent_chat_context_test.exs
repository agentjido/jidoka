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

    first = complete_turn(room, first_note <> padding, "first")
    second = complete_turn(room, second_message, "second")
    third = complete_turn(room, "Third prompt." <> padding, "third")

    assert %{"history" => [], "summary" => nil} = first.packet
    assert third.session == first.session
    assert Enum.any?(third.packet["history"], & &1["truncated?"])
    refute Jason.encode!(third.packet) =~ omitted_note
    assert Enum.any?(third.messages, fn {_role, text} -> text =~ omitted_note end)

    # Populate the rest of the first summary batch with room messages that do not queue replies.
    for index <- 4..20 do
      assert {:ok, _message} =
               Jidoka.post_chat_message({:agent, @agent}, room, "Agent note #{index}.")
    end

    assert {previous, current} =
             Enum.reduce_while(1..12, third, fn index, previous ->
               current =
                 complete_turn(room, "Later prompt #{index}." <> padding, "later-#{index}")

               if current.session != previous.session do
                 {:halt, {previous, current}}
               else
                 {:cont, current}
               end
             end)

    assert {:ok, %{status: :closed} = closed} = Runtime.get_session(previous.session)
    assert {:ok, next} = Runtime.get_session(current.session)
    assert next.metadata["previous_session_id"] == closed.id
    assert next.metadata["chat_room_id"] == room

    assert {:ok, indexed} = Runtime.index_turn_history()
    assert indexed >= 4

    assert {:ok, %{entries: [%{session_id: session_id, sequence: sequence} = hit]}} =
             Jidoka.search_turn_history(@owner, room, %{"terms" => omitted_note})

    assert session_id == second.session
    assert session_id != current.session
    assert hit.excerpt =~ omitted_note

    read = %{"session_id" => session_id, "from_sequence" => sequence, "limit" => 1}

    assert {:ok, %{entries: [%{text: prefix, next_text_offset: offset}]}} =
             Jidoka.read_turn_history(@owner, room, read)

    assert {:ok, %{entries: [%{text: suffix, next_text_offset: nil}]}} =
             Jidoka.read_turn_history(@owner, room, Map.put(read, "text_offset", offset))

    assert prefix <> suffix == second_message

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
    assert second.packet["trigger"]["id"] in summary["sources"]["message_ids"]

    # Jido can independently select a smaller model request from that same saved Thread.
    assert {:ok, projection} = Projection.context(closed, %{max_messages: 2})
    assert projection.dropped_messages > 0
    assert [%{role: :user}, %{role: :assistant}] = ReqLLM.Context.to_list(projection.context)

    # Both old messages are still available in full, including the omitted detail.
    assert {:ok, %{next: cursor}} = Jidoka.read_chat_history(@owner, room, {:room, []})
    assert is_binary(cursor)

    assert {:ok, %{messages: [first_message, _, second_view | _], next: nil}} =
             Jidoka.read_chat_history(@owner, room, {:room, [before: cursor, limit: 50]})

    assert first_message.text == first_note <> padding
    assert second_view.text == second_message
    assert {:ok, %{id: ^room}} = Jidoka.open_agent_chat(@owner, @agent)

    assert {:ok, %{id: ^room}} = Jidoka.start_chat_conversation(@owner, @agent, "any-key")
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

  defp complete_turn(room, text, key) do
    {turn, session, messages, packet} = run_turn(room, text, key)
    assert packet["trigger"]["text"] == text
    assert {:ok, %{status: :completed}} = Jidoka.get_chat_turn(@owner, room, @agent, turn)
    %{session: session, messages: messages, packet: packet}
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
