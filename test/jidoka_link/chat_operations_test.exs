defmodule JidokaLinkTest.ChatOperationsTest do
  use ExUnit.Case, async: false

  import Mimic, only: [verify_on_exit!: 1]

  alias Jido.Signal
  alias JidokaTest.Integration.LinkClient

  @moduletag :unit
  @owner "owner"
  @caller {:human, @owner}
  @agent "research"
  @room "room_research"
  @thread "msg_root"
  @message "msg_reply"
  @now ~U[2026-12-03 11:30:00Z]

  setup :verify_on_exit!

  setup do
    Mimic.copy(Jidoka)
    :ok
  end

  test "maps room summaries, ownership, and active participants through the facade" do
    context =
      access([
        {"chat.rooms.list", @owner},
        {"chat.rooms.create", @owner},
        {"chat.rooms.get", @room},
        {"chat.rooms.open_dm", @agent},
        {"chat.rooms.add_agent", @room}
      ])

    room = %{
      id: @room,
      owner: @caller,
      title: "Research Room",
      kind: :group,
      status: :active,
      agents: [%{agent_id: @agent}],
      participants: [%{principal: @caller}, %{principal: {:agent, @agent}}],
      inserted_at: @now
    }

    Mimic.expect(Jidoka, :create_chat_group, fn @caller, [], %{title: "Research Room"} ->
      {:ok, room}
    end)

    assert {:ok, summary} = JidokaLink.chat(context, {:create_room, "Research Room"})

    assert summary == %{
             "room_id" => @room,
             "title" => "Research Room",
             "kind" => "group",
             "status" => "active",
             "agent_ids" => [@agent],
             "owner" => %{"kind" => "human", "id" => @owner},
             "inserted_at" => "2026-12-03T11:30:00Z",
             "preview" => nil,
             "direct_agent_id" => nil,
             "separate_chat" => false
           }

    Mimic.expect(Jidoka, :list_chat_rooms, fn @caller, [] ->
      {:ok, %{rooms: [room], next: nil}}
    end)

    assert {:ok, %{"rooms" => [^summary], "next" => nil}} = JidokaLink.chat(context, :list)

    reply =
      LinkClient.signal("query", "chat.rooms.list", %{
        "limit" => 5,
        "after" => "cursor",
        "options" => %{"limit" => 2, "agent_id" => @agent}
      })

    Mimic.expect(Jidoka, :list_chat_rooms, fn @caller,
                                              [limit: 2, after: "cursor", agent_id: @agent] ->
      {:ok, %{rooms: [room], next: "next"}}
    end)

    assert {:ok, %Signal{data: %{"result" => %{"rooms" => [^summary], "next" => "next"}}}} =
             JidokaLink.handle(context, reply)

    participants = [%{"kind" => "human", "id" => @owner}, %{"kind" => "agent", "id" => @agent}]
    Mimic.expect(Jidoka, :get_chat_room, fn @caller, @room -> {:ok, room} end)

    assert {:ok, %{"room_id" => @room, "participants" => ^participants}} =
             JidokaLink.chat(context, {:get, @room})

    Mimic.expect(Jidoka, :get_agent_definition, fn @agent -> {:ok, %{id: @agent}} end)
    Mimic.expect(Jidoka, :add_chat_member, fn @caller, @room, {:agent, @agent} -> {:ok, room} end)

    assert {:ok, %{"participants" => ^participants}} =
             JidokaLink.chat(context, {:add_agent, @room, @agent})

    direct =
      room
      |> Map.drop([:owner, :participants])
      |> Map.merge(%{owner_user_id: @owner, kind: :direct, direct_agent_id: @agent})

    Mimic.expect(Jidoka, :open_agent_chat, fn @caller, @agent -> {:ok, direct} end)

    assert {:ok, %{"kind" => "direct", "direct_agent_id" => @agent}} =
             JidokaLink.chat(context, {:open_dm, @agent})

    Mimic.expect(Jidoka, :get_chat_room, fn @caller, @room -> {:ok, direct} end)
    assert {:ok, %{"participants" => ^participants}} = JidokaLink.chat(context, {:get, @room})
  end

  test "returns bounded history and a consistent message view with attachments and a card" do
    context = room_access(~w(chat.history chat.message.get chat.search))
    message = message()
    root = %{message | id: @thread, thread_id: nil, reply_to_id: nil}
    page = %{messages: [message], root: root, next: "next", direction: :forward, resume: "resume"}

    Mimic.expect(Jidoka, :read_chat_history, fn @caller,
                                                @room,
                                                {:thread, @thread, [limit: 4, after: "previous"]} ->
      {:ok, page}
    end)

    assert {:ok,
            %{
              "direction" => "forward",
              "next" => "next",
              "resume" => "resume",
              "root" => %{"message_id" => @thread},
              "messages" => [view]
            }} =
             JidokaLink.chat(
               context,
               {:history, @room, %{"thread_id" => @thread, "after" => "previous", "limit" => 4}}
             )

    assert view == %{
             "message_id" => @message,
             "sequence" => 8,
             "author" => %{"kind" => "agent", "id" => @agent},
             "text" => "Saved message",
             "thread_id" => @thread,
             "reply_to_id" => @thread,
             "reply_count" => 0,
             "timestamp" => @now,
             "attachments" => [%{"name" => "notes.txt", "size" => 12}],
             "truncated" => false,
             "interaction" => %{"type" => "choice"}
           }

    for {request, query} <- [
          {{:history, @room}, {:room, []}},
          {{:history, @room, %{"timeline" => true}}, {:timeline, []}}
        ] do
      Mimic.expect(Jidoka, :read_chat_history, fn @caller, @room, ^query ->
        {:ok, %{messages: [], next: nil, direction: :backward}}
      end)

      assert {:ok, %{"direction" => "backward", "messages" => [], "next" => nil, "resume" => nil}} =
               JidokaLink.chat(context, request)
    end

    Mimic.expect(Jidoka, :read_chat_history, fn @caller, @room, {:message_view, @message} ->
      {:ok, message}
    end)

    assert {:ok, ^view} = JidokaLink.chat(context, {:get_message, @room, @message})

    Mimic.expect(Jidoka, :read_chat_history, fn @caller,
                                                @room,
                                                {:search, "saved", [limit: 2, before: "cursor"]} ->
      {:ok, %{messages: [message], next: "older"}}
    end)

    assert {:ok, %{"messages" => [^view], "next" => "older"}} =
             JidokaLink.chat(
               context,
               {:search, @room, "saved", %{"limit" => 2, "before" => "cursor"}}
             )
  end

  test "uses the requested thread and mentions for posts and returns the saved interaction response" do
    context = room_access(~w(chat.post chat.card.respond))

    Mimic.expect(Jidoka, :post_chat_message, fn @caller, @room, attrs, opts ->
      assert attrs == %{
               text: "Discussion",
               thread_id: @thread,
               reply_to_id: @message,
               mentions: [{:agent, @agent}]
             }

      assert opts == [idempotency_key: "client-post", approved_link_receipt: nil]
      {:ok, %{id: "msg_post"}}
    end)

    request =
      LinkClient.signal("command", "chat.post", %{
        "room_id" => @room,
        "text" => "Discussion",
        "retry_key" => "client-post",
        "reply_to_id" => @message,
        "options" => %{"thread_id" => @thread, "mention_agent_ids" => [@agent]},
        "mention_agent_ids" => ["ignored"]
      })

    assert {:ok,
            %Signal{
              data: %{
                "status" => "ok",
                "result" => %{"room_id" => @room, "message_id" => "msg_post"}
              }
            }} =
             JidokaLink.handle(context, request)

    Mimic.expect(Jidoka, :respond_to_chat_card, fn @caller, @room, @message, "yes" ->
      {:ok, %{id: "msg_selection"}}
    end)

    assert {:ok, %{"message_id" => "msg_selection", "room_id" => @room}} =
             JidokaLink.chat(context, {:respond_to_card, @room, @message, "yes"})

    Mimic.expect(Jidoka, :respond_to_chat_card, fn @caller, @room, @message, "yes" ->
      {:error, :interaction_already_answered}
    end)

    assert {:error, %{"code" => "interaction_already_answered"}} =
             JidokaLink.chat(context, {:respond_to_card, @room, @message, "yes"})
  end

  test "converts reply status and reports access, validation, and backend errors as public codes" do
    context = room_access(~w(chat.thread.reply_status chat.rooms.get))

    replies = [
      %{id: "reply_1", agent_id: @agent, message_id: @message, status: :pending, owned?: false}
    ]

    expected = %{
      "replies" => [
        %{
          "turn_id" => "reply_1",
          "agent_id" => @agent,
          "message_id" => @message,
          "status" => "pending",
          "owned" => false
        }
      ]
    }

    Mimic.expect(Jidoka, :chat_thread_reply_status, fn @caller, @room, @thread ->
      {:ok, replies}
    end)

    Mimic.expect(Jidoka, :chat_private_reply_status, fn @caller, @room -> {:ok, replies} end)
    Mimic.expect(Jidoka, :chat_operator_reply_status, fn @caller, @room -> {:ok, replies} end)
    assert {:ok, ^expected} = JidokaLink.chat(context, {:thread_reply_status, @room, @thread})
    assert {:ok, ^expected} = JidokaLink.chat({:private_reply_status, @caller, @room})
    assert {:ok, ^expected} = JidokaLink.chat({:operator_reply_status, @caller, @room})

    for {reason, code} <- [
          {:room_not_found, "room_not_found"},
          {:invalid_chat_principal, "forbidden"},
          {:invalid_room, "invalid_input"},
          {:storage_unavailable, "operation_failed"}
        ] do
      Mimic.expect(Jidoka, :get_chat_room, fn @caller, @room -> {:error, reason} end)
      assert {:error, %{"code" => ^code}} = JidokaLink.chat(context, {:get, @room})
    end
  end

  test "passes the retry key from the published start selector" do
    context = access([{"chat.start", @agent}])

    Mimic.expect(Jidoka, :start_chat_conversation, fn @caller, @agent, "retry" ->
      {:ok, %{id: @room}}
    end)

    assert {:ok, %{"room_id" => @room}} = JidokaLink.chat(context, {:start, @agent, "retry"})
  end

  test "correlates an Operator write outcome with the turn and Action call" do
    test = self()
    event = [:jidoka, :link, :write, :result]
    handler_id = {__MODULE__, make_ref()}

    Mimic.copy(Jidoka.Chat)

    Mimic.stub(Jidoka.Chat, :record_turn_event, fn "reply_operator",
                                                   :link_write,
                                                   _details,
                                                   nil,
                                                   _at ->
      :ok
    end)

    :ok = :telemetry.attach(handler_id, event, &__MODULE__.forward_outcome/4, test)
    on_exit(fn -> :telemetry.detach(handler_id) end)

    input = %{"room_id" => @room, "text" => "Posted by Operator", "retry_key" => "op-post"}
    trace = %{turn_id: "reply_operator", jido_tool_call_id: "action-call"}
    principal = {:agent, "operator"}

    Mimic.expect(Jidoka, :post_chat_message, fn ^principal,
                                                @room,
                                                %{text: "Posted by Operator"},
                                                [
                                                  idempotency_key: "op-post",
                                                  approved_link_receipt: nil
                                                ] ->
      {:ok, %{id: @message}}
    end)

    assert {:ok, %{"message_id" => @message}} =
             JidokaLink.operator_call(@room, "chat.post", input, trace)

    assert_received {:write,
                     %{
                       name: "chat.post",
                       turn_id: "reply_operator",
                       call_id: "action-call",
                       link_request_id: request,
                       target_id: @room,
                       grant: "chat.post",
                       status: :ok,
                       reason: nil,
                       message_id: @message
                     }}

    assert is_binary(request)

    Mimic.expect(Jidoka, :post_chat_message, fn ^principal, @room, _, _ ->
      {:error, :message_conflict}
    end)

    assert {:error, %{"code" => "message_conflict"}} =
             JidokaLink.operator_call(@room, "chat.post", input, trace)

    assert_received {:write, %{status: :error, reason: "message_conflict", message_id: nil}}
  end

  def forward_outcome(_event, %{system_time: _time}, metadata, test),
    do: send(test, {:write, metadata})

  defp message do
    %{
      id: @message,
      sequence: 8,
      author: %{kind: :agent, id: @agent},
      text: "Saved message",
      thread_id: @thread,
      reply_to_id: @thread,
      timestamp: @now,
      truncated?: false,
      attachments: [%{name: "notes.txt", size: 12}],
      interaction: %{"type" => "choice"}
    }
  end

  defp access(grants), do: %{principal: @caller, grants: MapSet.new(grants)}
  defp room_access(operations), do: access(Enum.map(operations, &{&1, @room}))
end
