defmodule Jidoka.Chat.ApiUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Chat.Message
  alias Jidoka.{Chat, Storage}
  alias Jidoka.Chat.{Domain, Membership, ReplyWork, Room, RoomMessage, RoomSettings, Summary}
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
      assert {:error, :invalid_chat_post} = Chat.post_message(@owner, @room, post, options)
    end

    assert {:error, :invalid_chat_principal} = Chat.post_message(nil, @room, "Text")
    assert {:error, :invalid_chat_post} = Chat.prompt(@owner, @room, @agent, "Text", nil)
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
             Chat.post_message(@owner, @room, post, idempotency_key: "once")

    assert_received {:mention, 1}
    assert_received {:mention, 2}

    assert {:ok, ^message} = Chat.post_message(@owner, @room, post, idempotency_key: "once")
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
             Chat.get_turn(@owner, @room, @agent, @turn)

    assert {:error, :room_not_found} = Chat.get_turn("observer", @room, @agent, @turn)

    expect(PubSub, :subscribe, fn Jidoka.PubSub, "chat_turn:reply_review" -> :ok end)
    assert :ok = Chat.subscribe_turn(@owner, @room, @agent, @turn)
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

    assert :ok = Chat.subscribe_reply_progress(@owner, @room)
    assert {:error, :room_not_found} = Chat.subscribe_reply_progress("observer", @room)

    event = {:text, "partial"}

    expect(PubSub, :broadcast, fn Jidoka.PubSub,
                                  "chat_reply_progress:room_review:owner",
                                  {:chat_reply_progress, @room, @turn, ^event} ->
      :ok
    end)

    assert :ok = Chat.publish_reply_progress(@owner, @room, @turn, event)
  end

  test "makes summaries readable to members and writable only by the owner" do
    managed()
    expect(Ash, :read_one, fn %Ash.Query{resource: Summary}, @opts -> {:ok, nil} end)
    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage}, @opts -> {:ok, []} end)

    assert {:ok, %{summary: nil, revision: 0, messages: []}} =
             Chat.summary_batch("observer", @room)

    assert {:error, :room_not_found} = Chat.save_summary("observer", @room, nil, 0, [], "Text")
    assert {:error, :invalid_chat_summary} = Chat.save_summary(@owner, @room, nil, 0, [], "")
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
    %RoomMessage{id: message.id, room_id: @room, payload: Message.to_map(message)}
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
