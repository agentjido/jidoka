defmodule Jidoka.Chat.ApiUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Chat.Message
  alias Jidoka.{Chat, Storage}

  alias Jidoka.Chat.{
    Domain,
    Interaction,
    Membership,
    ReplyWork,
    Room,
    RoomMessage,
    RoomSettings,
    Summary
  }

  alias Phoenix.PubSub

  @owner "owner"
  @agent "reviewer"
  @room "room_review"
  @turn "reply_review"
  @opts [domain: Domain, authorize?: false]

  test "rejects malformed text, links, mentions, and retry keys before opening a transaction" do
    reject(&Ash.transact/2)

    for {post, options} <- [
          {%{text: " "}, []},
          {%{text: "text" <> <<0>>}, []},
          {%{text: String.duplicate("x", 16_001)}, []},
          {%{text: "Text", attachments: [%{filename: "../private", bytes: "data"}]}, []},
          {%{text: "Text", thread_id: ""}, []},
          {%{text: "Text", reply_to_id: <<255>>}, []},
          {%{text: "Text", mentions: [:anonymous]}, []},
          {%{text: "Text", mentions: Enum.map(1..51, &to_string/1)}, []},
          {%{text: "Text", unknown: true}, []},
          {"Text", [unknown: true]},
          {"Text", [idempotency_key: ""]},
          {"Text", %{}}
        ] do
      assert {:error, :invalid_chat_post} = Jidoka.post_chat_message(@owner, @room, post, options)
    end

    assert {:error, :invalid_chat_principal} = Jidoka.post_chat_message(nil, @room, "Text")
    assert {:error, :invalid_chat_post} = Jidoka.prompt_chat(@owner, @room, @agent, "Text", nil)
  end

  test "stores a portable post and its attachment once and sends a scoped notification on replay" do
    message_key = :crypto.hash(:sha256, :erlang.term_to_binary({1, @room, "human:owner", "once"}))
    id = "msg_" <> Base.url_encode64(message_key, padding: false)
    legacy(fn RoomMessage, ^id -> {:ok, Process.get(:saved_post)} end)
    stub(Ash, :read, fn %Ash.Query{resource: Membership}, @opts -> {:ok, []} end)
    transaction(1)
    expect(Ash, :read!, fn %Ash.Query{resource: RoomMessage, limit: 1}, @opts -> [] end)

    expect(Ash, :transact, fn [RoomMessage, _mentions], body -> {:ok, body.()} end)
    transaction(1)

    expect(Ash, :create, fn RoomMessage, attrs, _opts ->
      assert %{id: ^id, author_key: "human:owner", sequence: 1, thread_id: nil} = attrs
      message = Message.from_map(attrs.payload)
      assert %{role: :user, actor: %{id: @owner, kind: :human}} = message

      assert message.metadata["mentions"] == [
               %{"kind" => "agent", "id" => @agent},
               %{"kind" => "human", "id" => "observer"}
             ]

      record = struct!(RoomMessage, attrs)
      Process.put(:saved_post, record)
      {:ok, record}
    end)

    if Storage.target() == :desktop do
      repo = Storage.repo()

      expect(repo, :insert_all, fn "jidoka_chat_search", entries ->
        assert Enum.all?(entries, &(&1.message_id == id and &1.room_id == @room))
        {length(entries), nil}
      end)
    end

    for {principal, ordinal} <- [{"agent:reviewer", 1}, {"human:observer", 2}] do
      expect(Ash, :create, fn resource, attrs, _opts ->
        assert resource == Jidoka.Chat.MessageMention
        assert attrs.principal_key == principal
        assert attrs.sequence == 1
        send(self(), {:mention, ordinal})
        {:ok, struct!(resource, attrs)}
      end)
    end

    expect(Storage, :put_object, fn "notes" -> :ok end)

    expect(PubSub, :broadcast, 2, fn Jidoka.PubSub,
                                     "chat:room_review:human:owner",
                                     {:chat_changed, @room} ->
      :ok
    end)

    post = %{
      text: "Review this.",
      attachments: [%{filename: "notes.txt", bytes: "notes"}],
      mentions: [{:human, "observer"}, {:agent, @agent}, {:agent, @agent}]
    }

    assert {:ok, %Message{id: ^id} = message} =
             Jidoka.post_chat_message(@owner, @room, post, idempotency_key: "once")

    assert_received {:mention, 1}
    assert_received {:mention, 2}

    assert {:ok, ^message} =
             Jidoka.post_chat_message(@owner, @room, post, idempotency_key: "once")
  end

  test "a manual prompt and scheduled occurrence queue one scoped Turn under different authors" do
    cases = [
      {:human, @owner, :prompt,
       fn -> Jidoka.prompt_chat(@owner, @room, @agent, "Review this.", "once") end},
      {:system, "scheduler", :schedule,
       fn ->
         Chat.scheduled_prompt(@owner, @room, @agent, "Review this.", "once")
       end}
    ]

    for {kind, author, scope, send_prompt} <- cases do
      key =
        :crypto.hash(:sha256, :erlang.term_to_binary({1, {@room, scope}, "human:owner", "once"}))

      message_id = "msg_" <> Base.url_encode64(key, padding: false)
      digest = :crypto.hash(:sha256, Jason.encode!([@room, message_id, @agent]))
      turn_id = "reply_" <> Base.url_encode64(digest, padding: false)

      managed(@agent, fn
        RoomMessage, ^message_id -> {:ok, Process.get({:prompt_message, message_id})}
        ReplyWork, ^turn_id -> {:ok, %ReplyWork{id: turn_id, room_id: @room, agent_id: @agent}}
      end)

      transaction(1)
      expect(Ash, :transact, fn [RoomMessage, _mentions], body -> {:ok, body.()} end)
      transaction(1)
      expect(Ash, :read!, fn %Ash.Query{resource: RoomMessage}, @opts -> [] end)

      expect(Ash, :create, fn RoomMessage, attrs, _opts ->
        assert %{id: ^message_id, sequence: 1, search_text: "Review this."} = attrs
        assert %{actor: %{kind: ^kind, id: ^author}} = Message.from_map(attrs.payload)
        assert attrs.author_key == "#{kind}:#{author}"
        record = struct!(RoomMessage, attrs)
        Process.put({:prompt_message, message_id}, record)
        {:ok, record}
      end)

      if Storage.target() == :desktop do
        repo = Storage.repo()

        expect(repo, :insert_all, fn "jidoka_chat_search", entries ->
          assert Enum.all?(entries, &(&1.message_id == message_id))
          {length(entries), nil}
        end)
      end

      expect(Ash, :create, fn ReplyWork, attrs, [action: :create] ++ @opts ->
        assert %{
                 id: ^turn_id,
                 agent_id: @agent,
                 room_id: @room,
                 trigger_id: ^message_id,
                 scope: "timeline",
                 sequence: 1
               } = attrs

        {:ok, struct!(ReplyWork, attrs)}
      end)

      for {target, event} <- [
            {"chat:room_review:agent:reviewer", {:chat_changed, @room}},
            {"chat:room_review:human:owner", {:chat_changed, @room}},
            {"chat:turn_traces", :chat_trace_changed},
            {"chat:reply_work", :chat_reply_work_available}
          ] do
        expect(PubSub, :broadcast, fn Jidoka.PubSub, ^target, ^event -> :ok end)
      end

      assert {:ok, ^turn_id} = send_prompt.()
      assert {:ok, ^turn_id} = send_prompt.()
    end
  end

  test "an interaction reply is restricted to its recipient and can replay only the same choice" do
    card = %{
      "kind" => "decision",
      "title" => "Release review",
      "body" => "Select a report.",
      "options" => ["Summary", "Details"]
    }

    content =
      Interaction.content(
        "~~~ignored~~~
" <> "```jidoka-card
" <> Jason.encode!(card) <> "
```",
        "human:owner"
      )

    source = %{message("card", :agent, @agent) | content: content}
    response_id = Interaction.response_id(@room, "human:owner", source.id)
    response = %{message(response_id, :human, @owner) | metadata: %{"card_choice" => "Summary"}}

    managed(@agent, fn
      RoomMessage, ^response_id -> {:ok, stored(response)}
      ReplyWork, "reply_" <> _ = id -> {:ok, %ReplyWork{id: id, room_id: @room, agent_id: @agent}}
    end)

    expect(Ash, :read_one, 4, fn %Ash.Query{resource: RoomMessage}, @opts ->
      {:ok, stored(source)}
    end)

    transaction(2)

    assert {:error, :invalid_chat_interaction} =
             Jidoka.respond_to_chat_card("observer", @room, "card", "1")

    assert {:ok, ^response} = Jidoka.respond_to_chat_card(@owner, @room, "card", "1")

    assert {:error, :interaction_already_answered} =
             Jidoka.respond_to_chat_card(@owner, @room, "card", "2")

    assert {:error, :invalid_chat_interaction} =
             Jidoka.respond_to_chat_card(@owner, @room, "card", "missing")
  end

  test "only authorized callers read transcripts and subscribe to room updates" do
    legacy(fn _resource, _id -> flunk("unexpected read") end)
    post = message("post-1", :human, @owner)

    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage, limit: 1}, @opts ->
      {:ok, [stored(post)]}
    end)

    assert {:ok, [^post]} = Jidoka.list_chat_messages(@owner, @room, limit: 1)
    assert {:error, :room_not_found} = Jidoka.list_chat_messages("observer", @room)

    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, @opts -> {:ok, stored(post)} end)
    assert {:ok, ^post} = Jidoka.read_chat_history(@owner, @room, {:message, "post-1"})

    assert {:error, :room_not_found} =
             Jidoka.read_chat_history("observer", @room, {:message, "post-1"})

    expect(PubSub, :subscribe, fn Jidoka.PubSub, "chat:room_review:human:owner" -> :ok end)
    expect(PubSub, :unsubscribe, fn Jidoka.PubSub, "chat:room_review:human:owner" -> :ok end)
    assert :ok = Jidoka.subscribe_chat(@owner, @room)
    assert {:error, :room_not_found} = Jidoka.subscribe_chat("observer", @room)
    assert :ok = Jidoka.unsubscribe_chat(@owner, @room)
  end

  test "allows only the trigger author to read or subscribe to a Turn" do
    author = message("post-1", :human, @owner)

    work = %ReplyWork{
      id: @turn,
      room_id: @room,
      agent_id: @agent,
      trigger_id: author.id,
      status: :prepared
    }

    managed(@agent, fn ReplyWork, @turn -> {:ok, work} end)

    expect(Ash, :read_one, 3, fn %Ash.Query{resource: RoomMessage}, @opts ->
      {:ok, stored(author)}
    end)

    assert {:ok, %{status: :pending, message_id: "post-1"}} =
             Jidoka.get_chat_turn(@owner, @room, @agent, @turn)

    assert {:error, :room_not_found} = Jidoka.get_chat_turn("observer", @room, @agent, @turn)

    expect(PubSub, :subscribe, fn Jidoka.PubSub, "chat_turn:reply_review" -> :ok end)
    assert :ok = Jidoka.subscribe_chat_turn(@owner, @room, @agent, @turn)

    expect(PubSub, :unsubscribe, fn Jidoka.PubSub, "chat_turn:reply_review" -> :ok end)
    assert :ok = Jidoka.unsubscribe_chat_turn(@turn)
  end

  test "reserves scheduler Turns and Operator progress notifications for the room owner" do
    work = %ReplyWork{
      id: @turn,
      room_id: @room,
      agent_id: "operator",
      trigger_id: "scheduled",
      status: :pending
    }

    source = message("scheduled", :system, "scheduler")

    managed("operator", fn ReplyWork, @turn -> {:ok, work} end)

    expect(Ash, :read_one, 2, fn %Ash.Query{resource: RoomMessage}, @opts ->
      {:ok, stored(source)}
    end)

    assert {:ok, %{id: @turn}} = Chat.authorized_turn(@owner, @room, "operator", @turn)
    assert {:error, :room_not_found} = Chat.authorized_turn("observer", @room, "operator", @turn)

    expect(PubSub, :subscribe, fn Jidoka.PubSub, "chat_reply_progress:room_review:owner" ->
      :ok
    end)

    assert :ok = Jidoka.subscribe_chat_reply_progress(@owner, @room)
    assert {:error, :room_not_found} = Jidoka.subscribe_chat_reply_progress("observer", @room)

    event = {:text, "partial"}

    expect(PubSub, :broadcast, fn Jidoka.PubSub,
                                  "chat_reply_progress:room_review:owner",
                                  {:chat_reply_progress, @room, @turn, ^event} ->
      :ok
    end)

    assert :ok = Chat.publish_reply_progress(@owner, @room, @turn, event)

    expect(PubSub, :unsubscribe, fn Jidoka.PubSub, "chat_reply_progress:room_review:owner" ->
      :ok
    end)

    assert :ok = Jidoka.unsubscribe_chat_reply_progress(@owner, @room)
  end

  test "reports replies only for accessible thread roots" do
    root = message("root", :human, @owner)
    nested = %{message("nested", :human, @owner) | thread_id: root.id}
    managed()

    for post <- [root, nested] do
      expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, @opts ->
        {:ok, stored(post)}
      end)
    end

    expect(Ash, :read, fn %Ash.Query{resource: ReplyWork, filter: filter}, @opts ->
      assert inspect(filter) =~ "thread:root"

      {:ok,
       [
         %ReplyWork{
           id: @turn,
           room_id: @room,
           agent_id: @agent,
           status: :pending,
           trigger_id: root.id,
           trigger: %RoomMessage{author_key: "human:owner"}
         }
       ]}
    end)

    assert {:ok, [%{id: @turn, status: :pending, owned?: true}]} =
             Jidoka.chat_thread_reply_status(@owner, @room, root.id)

    assert {:error, :thread_not_found} = Jidoka.chat_thread_reply_status(@owner, @room, nested.id)

    assert {:error, :invalid_chat_principal} =
             Jidoka.chat_thread_reply_status(nil, @room, root.id)
  end

  test "keeps the Operator status and Session private to the room owner" do
    id = "msg_question"
    digest = :crypto.hash(:sha256, Jason.encode!([@room, id, "operator"]))
    work_id = "reply_" <> Base.url_encode64(digest, padding: false)
    managed("operator", fn ReplyWork, ^work_id -> Process.get(:operator_work) end)

    stub(Ash, :read, fn
      %Ash.Query{resource: Membership}, @opts ->
        {:ok, [member("agent:operator"), member("human:owner")]}

      %Ash.Query{resource: ReplyWork, filter: filter}, @opts ->
        assert inspect(filter) =~ "operator"
        {:ok, []}
    end)

    assert {:ok, []} = Jidoka.chat_operator_reply_status(@owner, @room)
    assert {:ok, []} = Jidoka.chat_private_reply_status(@owner, @room)
    assert {:error, :room_not_found} = Jidoka.chat_operator_reply_status("observer", @room)
    assert {:error, :room_not_found} = Jidoka.chat_private_reply_status("observer", @room)
    assert {:error, :room_not_found} = Chat.operator_reply_session(@owner, @room, nil)

    work = %ReplyWork{id: work_id, room_id: @room, agent_id: "operator", session_id: "session"}
    Process.put(:operator_work, {:ok, work})
    assert {:ok, {"session", ^work_id}} = Chat.operator_reply_session(@owner, @room, id)

    Process.put(:operator_work, {:ok, nil})
    assert {:ok, {nil, nil}} = Chat.operator_reply_session(@owner, @room, id)

    Process.put(:operator_work, {:error, :connection_lost})
    assert {:error, :chat_storage_error} = Chat.operator_reply_session(@owner, @room, id)
  end

  test "makes summaries readable to members and writable only by the owner" do
    managed()
    expect(Ash, :read_one, fn %Ash.Query{resource: Summary}, @opts -> {:ok, nil} end)
    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage}, @opts -> {:ok, []} end)

    assert {:ok, %{summary: nil, revision: 0, messages: []}} =
             Jidoka.chat_summary_batch("observer", @room)

    assert {:error, :room_not_found} =
             Jidoka.save_chat_summary("observer", @room, nil, 0, [], "Text")

    assert {:error, :invalid_chat_summary} =
             Jidoka.save_chat_summary(@owner, @room, nil, 0, [], "")
  end

  test "keeps imported messages confined to the requested room and authority" do
    imported = message("post-1", :human, @owner)
    legacy(fn RoomMessage, "post-1" -> {:ok, stored(imported)} end)

    assert {:error, :invalid_room_messages} =
             Chat.append_messages(@owner, @room, [%{imported | room_id: "other"}])

    assert {:error, :room_not_found} = Chat.append_messages("observer", @room, [imported])
    assert {:error, :invalid_room_messages} = Chat.append_messages(@owner, @room, nil)

    assert :ok = Chat.append_messages(@owner, @room, [imported])
  end

  defp managed(agent \\ @agent, extra \\ fn _, _ -> flunk("unexpected resource") end) do
    keys = ["agent:" <> agent, "human:owner"]

    settings = %RoomSettings{
      room_id: @room,
      kind: :dm,
      owner_key: "human:owner",
      participants: %{"keys" => keys}
    }

    owner = member("human:owner")
    target = member("agent:" <> agent)

    stub(Ash, :get, fn
      Room, @room, _opts -> {:ok, room()}
      RoomSettings, @room, _opts -> {:ok, settings}
      Membership, %{room_id: @room, principal_key: key}, _opts -> {:ok, member(key)}
      resource, id, _opts -> extra.(resource, id)
    end)

    stub(Ash, :read, fn %Ash.Query{resource: Membership}, @opts -> {:ok, [target, owner]} end)
  end

  defp legacy(extra) do
    stub(Ash, :get, fn
      Room, @room, _opts -> {:ok, room()}
      RoomSettings, @room, _opts -> {:ok, nil}
      resource, id, _opts -> extra.(resource, id)
    end)
  end

  defp room, do: %Room{id: @room, owner_user_id: @owner, status: :open, title: "Review"}

  defp member(key),
    do: %Membership{room_id: @room, principal_key: key, active: true, response_policy: :manual}

  defp message(id, kind, author) do
    Message.new(%{
      id: id,
      room_id: @room,
      actor: %{kind: kind, id: author},
      content: "Review this."
    })
  end

  defp stored(message) do
    %RoomMessage{
      id: message.id,
      room_id: @room,
      thread_id: message.thread_id,
      reply_to_id: message.reply_to_id,
      payload: Message.to_map(message)
    }
  end

  defp transaction(count) do
    expect(Ash, :transact, count, fn [Room], body ->
      case body.() do
        {:ok, _value} = result -> {:ok, result}
        {:error, _reason} = error -> error
      end
    end)
  end
end
