defmodule Jidoka.Chat.RepliesUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Chat.Message

  alias Jidoka.Chat.{
    Domain,
    Membership,
    Replies,
    ReplyWork,
    Room,
    RoomMessage,
    RoomSettings,
    Summary,
    TurnEvents
  }

  alias Jidoka.{Chat, Storage}
  alias Phoenix.PubSub

  @room "room-review"
  @turn "reply-review"
  @agent "reviewer"
  @trigger "question"
  @owner "human:owner"
  @opts [domain: Domain, authorize?: false]

  test "queues only automatic and mentioned Agents for a human post" do
    post =
      message("human", "owner", "Review this", %{
        "mentions" => [%{"kind" => "agent", "id" => "mentioned"}]
      })

    selected = ~w(always mentioned)
    expect(Ash, :get, fn RoomMessage, @trigger, @opts -> {:ok, record(post, 8, "root")} end)

    for agent <- selected do
      expect(Ash, :create, fn ReplyWork, attrs, [action: :create] ++ @opts ->
        assert %{
                 id: "reply_" <> _,
                 room_id: @room,
                 trigger_id: @trigger,
                 sequence: 8,
                 scope: "thread:root",
                 agent_id: ^agent
               } = attrs

        {:ok, struct!(ReplyWork, attrs)}
      end)
    end

    members = [
      member("always", :always),
      member("manual", :manual),
      member("unmentioned", :mentioned),
      member("mentioned", :mentioned),
      %{principal_key: @owner, response_policy: :manual}
    ]

    assert {:ok, true} = Replies.enqueue(post, members, nil)
    assert {:ok, false} = Replies.enqueue(post, [member("manual", :manual)], nil)
  end

  test "does not let an Agent reply to itself or exceed the Agent reply budget" do
    post =
      message("agent", @agent, "Check this", %{
        "mentions" => [
          %{"kind" => "agent", "id" => @agent},
          %{"kind" => "agent", "id" => "auditor"}
        ]
      })

    repo(
      one: fn query ->
        assert query.from.source == {"jidoka_chat_reply_work", nil}
        assert {values, _} = Enum.unzip(List.first(query.wheres).params)
        assert @room in values and "auditor" in values
        4
      end
    )

    assert {:ok, false} =
             Replies.enqueue(post, [member(@agent, :always), member("auditor", :mentioned)], nil)
  end

  test "records an approved Link receipt with each newly queued Turn" do
    prompt = message("human", "owner", "Check this")
    expect(Ash, :get, fn RoomMessage, @trigger, @opts -> {:ok, record(prompt, 1)} end)
    expect(Ash, :create, fn ReplyWork, attrs, _opts -> {:ok, struct!(ReplyWork, attrs)} end)

    repo(
      insert_all: fn TurnEvents, [event], [log: false] ->
        assert %{
                 stage: "link_write",
                 turn_id: "reply_" <> _,
                 details: %{
                   "message_id" => @trigger,
                   "approval_id" => "approve-1",
                   "grant" => "chat"
                 }
               } = event

        refute Map.has_key?(event.details, "call_id")
        {1, nil}
      end
    )

    receipt = %{
      turn_id: "parent-turn",
      call_id: "private-call",
      approval_id: "approve-1",
      grant: "chat"
    }

    assert {:ok, true} = Replies.enqueue(prompt, [member(@agent, :always)], receipt)
  end

  test "prompt retries use the same scoped Turn and report a missing retry" do
    prompt = message("human", "owner", "Review this")
    expect(Ash, :get, fn RoomMessage, @trigger, @opts -> {:ok, record(prompt, 8)} end)
    expect(Ash, :create, fn ReplyWork, attrs, _opts -> {:ok, struct!(ReplyWork, attrs)} end)
    assert {:ok, id} = Replies.enqueue_prompt(prompt, @agent, nil)

    expect(Ash, :get, fn ReplyWork, ^id, _opts -> {:ok, work(id: id)} end)
    assert {:ok, ^id} = Replies.enqueue_prompt(prompt, @agent, prompt)

    expect(Ash, :get, fn ReplyWork, ^id, _opts -> {:ok, nil} end)
    assert {:error, :turn_not_found} = Replies.enqueue_prompt(prompt, @agent, prompt)
  end

  test "a room status lists pending work and only the latest failure" do
    own = %RoomMessage{author_key: @owner}
    other = %RoomMessage{author_key: "human:other"}
    latest = work(status: :done, failure: "provider_error", trigger: own)
    waiting = work(id: "waiting", status: :prepared, trigger: other)
    prior = work(id: "prior", status: :done, failure: "cancelled", trigger: own)

    expect(Ash, :read, fn %Ash.Query{resource: ReplyWork, limit: 50}, @opts ->
      {:ok, [latest, waiting, prior]}
    end)

    assert {:ok,
            [
              %{id: @turn, status: :failed, owned?: true, agent_id: @agent, message_id: @trigger},
              %{id: "waiting", status: :pending, owned?: false}
            ]} = Replies.room_status(@room, @agent, @owner)

    expect(Ash, :read, fn %Ash.Query{resource: ReplyWork}, @opts -> {:ok, [waiting, prior]} end)

    assert {:ok, [%{status: :pending}, %{status: :cancelled}]} =
             Replies.thread_status(@room, "root", @owner)
  end

  test "rejects a Turn from a different room or Agent and hides persistence errors" do
    expect(Ash, :get, 3, fn ReplyWork, @turn, _opts -> {:ok, work()} end)

    assert {:ok, %{room_id: @room, agent_id: @agent, status: :pending} = result} =
             Replies.work_for_turn(@room, @agent, @turn)

    refute Map.has_key?(result, :__struct__)
    assert {:error, :turn_not_found} = Replies.work_for_turn("another", @agent, @turn)
    assert {:error, :turn_not_found} = Replies.work_for_turn(@room, "another", @turn)

    expect(Ash, :get, fn ReplyWork, @turn, _opts -> {:error, :database_unavailable} end)
    assert {:error, :chat_storage_error} = Replies.work_for_turn(@room, @agent, @turn)
  end

  test "completed work reads only its own stored reply" do
    reply = message("agent", @agent, "Complete")

    expect(Ash, :get, fn RoomMessage, "msg_" <> _ = id, _opts ->
      {:ok, %RoomMessage{payload: Message.to_map(%{reply | id: id})}}
    end)

    assert {:ok, %{status: :completed, reply: %{id: "msg_" <> _, text: "Complete"}}} =
             Replies.outcome(work(status: :done))

    expect(Ash, :get, fn RoomMessage, "msg_" <> _, _opts ->
      {:ok, %RoomMessage{payload: Message.to_map(%{reply | room_id: "other"})}}
    end)

    assert {:error, :chat_storage_error} = Replies.outcome(work(status: :done))
  end

  test "reads ready work, retry time, and the preceding committed Turn" do
    expect(Ash, :read_one, fn %Ash.Query{
                                resource: ReplyWork,
                                limit: 1,
                                sort: [sequence: :asc, id: :asc]
                              },
                              @opts ->
      {:ok, work()}
    end)

    assert {:ok, %{id: @turn, status: :pending}} = Chat.reply_work(:next)

    expect(Ash, :read_one, fn %Ash.Query{resource: ReplyWork, limit: 1, sort: [retry_after: :asc]},
                              @opts ->
      {:ok, work(retry_after: 3_000)}
    end)

    assert {:ok, 3_000} = Chat.reply_work(:next_retry_at)

    expect(Ash, :read_one, fn %Ash.Query{
                                resource: ReplyWork,
                                filter: filter,
                                limit: 1,
                                sort: [sequence: :desc]
                              },
                              @opts ->
      assert inspect(filter) =~ "is_nil(failure)"
      {:ok, work(id: "earlier", session_id: "session-1", status: :done)}
    end)

    assert {:ok, %{id: "earlier", session_id: "session-1"}} = Chat.reply_work({:previous, work()})

    expect(Ash, :exists, 2, fn %Ash.Query{resource: ReplyWork, filter: filter}, @opts ->
      assert inspect(filter) =~ @room
      {:ok, true}
    end)

    assert {:ok, true} = Chat.reply_work({:earlier?, work()})
    assert {:ok, true} = Chat.reply_work({:open?, @room, @agent})
  end

  test "prepares a pending direct-chat Turn with the room context and prior Session" do
    pending = work()

    stub(Ash, :get, fn
      ReplyWork, @turn, _opts ->
        {:ok, pending}

      Room, @room, _opts ->
        {:ok, %Room{id: @room, owner_user_id: "owner"}}

      RoomSettings, @room, _opts ->
        {:ok,
         %RoomSettings{
           room_id: @room,
           owner_key: @owner,
           kind: :dm,
           participants: %{"keys" => ["agent:reviewer", @owner]}
         }}

      Membership, %{room_id: @room, principal_key: "agent:reviewer"}, _opts ->
        {:ok, %Membership{active: true}}
    end)

    expect(Ash, :read, fn %Ash.Query{resource: Membership}, @opts -> {:ok, []} end)
    expect(Ash, :read_one, fn %Ash.Query{resource: Summary}, @opts -> {:ok, nil} end)
    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage}, @opts -> {:ok, []} end)

    packet = %{trigger: %{id: @trigger}, history: []}

    expect(Jidoka.Chat, :read_history, fn {:agent, @agent}, @room, {:context, @trigger, :room} ->
      {:ok, packet}
    end)

    transact()

    expect(Ash, :update, fn %ReplyWork{status: :pending} = work, attrs, _opts ->
      assert attrs == %{
               status: :prepared,
               context: %{"packet" => packet, "previous_session_id" => "old-session"},
               session_id: "new-session",
               retry_after: 0
             }

      {:ok, struct!(work, attrs)}
    end)

    record_event("prepared")
    notice(:prepared)

    assert {:ok, %{status: :prepared, session_id: "new-session", context: %{"packet" => ^packet}}} =
             Chat.reply_work({:prepare, @turn, "new-session", "old-session"})
  end

  test "cancelling a pending Turn completes it and emits one cancellation" do
    pending = work()
    transact()
    expect(Ash, :get, 2, fn ReplyWork, @turn, _opts -> {:ok, pending} end)

    expect(Ash, :update, fn %ReplyWork{status: :pending} = work,
                            %{status: :done, failure: "cancelled"} = attrs,
                            _opts ->
      {:ok, struct!(work, attrs)}
    end)

    record_event("cancelled")
    notice(:cancelled)
    room_notice()

    assert {:ok, %{id: @turn, status: :cancelled}} = Chat.reply_work({:cancel, pending})

    transact()

    expect(Ash, :get, fn ReplyWork, @turn, _opts ->
      {:ok, work(status: :done, failure: "cancelled")}
    end)

    assert {:ok, %{status: :cancelled}} = Chat.reply_work({:cancel, pending})

    transact()
    expect(Ash, :get, fn ReplyWork, @turn, _opts -> {:ok, work(status: :done)} end)
    assert {:error, :turn_not_cancelable} = Chat.reply_work({:cancel, pending})
  end

  test "records failed publication and clears the context only on completion" do
    pending = work(status: :prepared, context: %{"packet" => %{private: "prompt"}})
    transact()
    expect(Ash, :get, 2, fn ReplyWork, @turn, _opts -> {:ok, pending} end)

    expect(Ash, :update, fn %ReplyWork{} = work,
                            %{status: :published, failure: "provider_error", retry_after: 0} =
                              attrs,
                            _opts ->
      {:ok, struct!(work, attrs)}
    end)

    record_event("failed", %{"reason" => "provider_error"})
    notice(:failed)
    room_notice()

    assert {:ok, %{status: :published, failure: "provider_error", context: context} = published} =
             Chat.reply_work({:publish, pending, {:error, :provider_error}})

    assert context == pending.context

    transact()

    expect(Ash, :get, fn ReplyWork, @turn, _opts ->
      {:ok, work(status: :published, context: context)}
    end)

    expect(Ash, :update, fn %ReplyWork{} = work,
                            %{status: :done, context: nil, retry_after: 0} = attrs,
                            _opts ->
      {:ok, struct!(work, attrs)}
    end)

    record_event("completed")
    notice(:completed)
    assert {:ok, %{status: :done, context: nil}} = Chat.reply_work({:complete, published})
  end

  test "deferral retains the prepared state and records the same retry time in the trace" do
    pending = work(status: :prepared)
    transact()
    expect(Ash, :get, fn ReplyWork, @turn, _opts -> {:ok, pending} end)

    expect(Ash, :update, fn %ReplyWork{status: :prepared} = work,
                            %{retry_after: retry_at},
                            _opts ->
      assert retry_at > System.system_time(:millisecond)
      send(self(), {:stored_retry, retry_at})
      {:ok, %{work | retry_after: retry_at}}
    end)

    repo(
      insert_all: fn TurnEvents, [event], [log: false] ->
        assert %{
                 turn_id: @turn,
                 stage: "retry_scheduled",
                 details: %{"reason" => "timeout", "retry_at" => retry_at}
               } = event

        assert_received {:stored_retry, ^retry_at}
        {1, nil}
      end
    )

    notice(:retry_scheduled)

    assert {:ok, %{status: :prepared, retry_after: retry_at}} =
             Chat.reply_work({:defer, pending, :timeout})

    assert is_integer(retry_at)
  end

  test "does not overwrite work published by another attempt or one with a failed read" do
    prepared = work(status: :prepared)
    published = work(status: :published)

    for {stored, error} <- [
          {{:ok, published}, :reply_conflict},
          {{:error, :connection_lost}, :chat_storage_error}
        ] do
      transact()
      expect(Ash, :get, fn ReplyWork, @turn, _opts -> stored end)
      assert {:error, ^error} = Chat.reply_work({:publish, prepared, {:ok, "Stale answer"}})

      transact()
      expect(Ash, :get, fn ReplyWork, @turn, _opts -> stored end)
      assert {:error, ^error} = Chat.reply_work({:defer, prepared})
    end

    transact()
    expect(Ash, :get, fn ReplyWork, @turn, _opts -> {:error, :connection_lost} end)
    assert {:error, :chat_storage_error} = Chat.reply_work({:cancel, prepared})

    expect(Ash, :get, fn ReplyWork, @turn, _opts -> {:ok, published} end)
    assert {:error, :reply_conflict} = Chat.reply_work({:prepare, @turn, "unused", nil})

    expect(Ash, :get, fn ReplyWork, @turn, _opts -> {:error, :connection_lost} end)
    assert {:error, :chat_storage_error} = Chat.reply_work({:prepare, @turn, "unused", nil})
  end

  test "records membership removal as a reply failure if the room closes during a Turn" do
    prepared = work(status: :prepared)
    transact()

    expect(Ash, :get, fn ReplyWork, @turn, _opts -> {:ok, prepared} end)

    expect(Ash, :get, fn Room, @room, _opts ->
      {:ok, %Room{id: @room, status: :closed}}
    end)

    expect(Ash, :get, fn ReplyWork, @turn, _opts -> {:ok, prepared} end)

    expect(Ash, :update, fn ^prepared, attrs, _opts ->
      assert attrs == %{failure: "membership_removed", retry_after: 0, status: :published}
      {:ok, struct!(prepared, attrs)}
    end)

    record_event("failed", %{"reason" => "membership_removed"})
    notice(:failed)
    room_notice()

    assert {:ok, %{id: @turn, status: :published, failure: "membership_removed"}} =
             Chat.reply_work({:publish, prepared, {:ok, "Do not post in the closed room"}})
  end

  test "publishes a scoped reply, advances the thread, and returns it once to the requesting Agent" do
    requester = "auditor"
    trigger = message("agent", requester, "Review this") |> record(8)
    trigger = %{trigger | author_key: "agent:auditor"}
    pending = work(status: :prepared, context: %{"packet" => %{}})
    turn_id = @turn
    digest = :crypto.hash(:sha256, Jason.encode!([turn_id]))
    reply_id = "msg_" <> Base.url_encode64(digest, padding: false)
    transact()
    expect(Ash, :transact, fn [RoomMessage, _mentions], body -> {:ok, body.()} end)

    stub(Ash, :get, fn
      Room, @room, _opts ->
        {:ok, %Room{id: @room, status: :open}}

      RoomSettings, @room, _opts ->
        {:ok, %RoomSettings{room_id: @room, kind: :group}}

      Membership, %{room_id: @room, principal_key: "agent:reviewer"}, _opts ->
        {:ok, member(@agent, :mentioned) |> Map.put(:active, true)}

      ReplyWork, @turn, _opts ->
        {:ok, pending}

      RoomMessage, @trigger, _opts ->
        {:ok, trigger}

      RoomMessage, ^reply_id, _opts ->
        {:ok, Process.get(:published)}
    end)

    expect(Ash, :read_one, 2, fn %Ash.Query{resource: RoomMessage}, @opts -> {:ok, trigger} end)
    expect(Ash, :read!, fn %Ash.Query{resource: RoomMessage}, @opts -> [trigger] end)

    expect(Ash, :create, fn RoomMessage, attrs, _opts ->
      assert %{
               id: ^reply_id,
               sequence: 9,
               author_key: "agent:reviewer",
               reply_author_key: "agent:auditor",
               reply_to_id: @trigger,
               thread_id: @trigger,
               payload: payload
             } = attrs

      shaped = Message.from_map(payload)
      assert Message.fallback_text(shaped) == "Reviewed."
      assert shaped.metadata["reply_work_id"] == @turn
      reply = struct!(RoomMessage, attrs)
      Process.put(:published, reply)
      {:ok, reply}
    end)

    expect(Ash, :update, fn ^trigger,
                            %{thread_activity_sequence: 9},
                            [action: :record_reply] ++ @opts ->
      {:ok, trigger}
    end)

    expect(Ash, :read, fn %Ash.Query{resource: Membership}, @opts ->
      {:ok, [member(requester, :mentioned)]}
    end)

    expect(Ash, :create, fn ReplyWork, attrs, [action: :create] ++ @opts ->
      assert %{
               agent_id: ^requester,
               trigger_id: ^reply_id,
               room_id: @room,
               sequence: 9,
               scope: "thread:" <> @trigger
             } = attrs

      {:ok, struct!(ReplyWork, attrs)}
    end)

    expect(Ash, :update, fn ^pending, attrs, [action: :update] ++ @opts ->
      assert attrs == %{status: :published, failure: nil, retry_after: 0}
      {:ok, struct!(pending, attrs)}
    end)

    repo(
      insert_all: fn TurnEvents, [event], [log: false] ->
        assert %{turn_id: @turn, stage: "reply_published", details: %{}} = event
        {1, nil}
      end,
      index: fn rows ->
        assert Enum.map(rows, & &1.term) == ["reviewed"]
        {length(rows), nil}
      end,
      one: fn _query -> 0 end,
      exists?: fn query ->
        assert [%{params: [{^reply_id, _}]}] = query.wheres
        true
      end
    )

    notice(:reply_published)
    room_notice()

    expect(PubSub, :broadcast, fn Jidoka.PubSub, "chat:turn_traces", :chat_trace_changed ->
      :ok
    end)

    expect(PubSub, :broadcast, fn Jidoka.PubSub, "chat:reply_work", :chat_reply_work_available ->
      :ok
    end)

    assert {:ok, %{id: @turn, status: :published, failure: nil}} =
             Chat.reply_work({:publish, pending, {:ok, "Reviewed."}})
  end

  test "reads the timestamp and selected message of a Turn without exposing unrelated data" do
    post = message("human", "owner", "Review this")
    record = %{record(post, 8) | occurred_at_ms: 10}

    expect(Ash, :get, fn ReplyWork, @turn, _opts -> {:ok, work()} end)

    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage, filter: filter}, @opts ->
      assert inspect(filter) =~ @trigger
      {:ok, record}
    end)

    assert {:ok, %{id: @trigger, text: "Review this", sequence: 8}} =
             Chat.inspect_turn_message(@turn, :submitted)

    repo(
      one: fn query ->
        assert query.from.source == {"jidoka_chat_messages", nil}
        assert [%{params: [{"msg_" <> _, _}]}] = query.wheres
        10
      end
    )

    assert Chat.reply_publication_time(@turn) == 10
  end

  test "counts orphaned references and selects successful recent Sessions for exactly one Agent" do
    repo(
      all: fn
        %{limit: %{expr: 51}, joins: [_, _]} ->
          [%{id: @turn, trigger_missing?: true, room_missing?: false}]

        %{limit: %{expr: 20}, wheres: [where]} ->
          assert Enum.any?(where.params, &(elem(&1, 0) == @agent))
          [%{id: "session", room_id: @room, at: 10}]
      end
    )

    assert {:ok, [%{id: @turn, trigger_missing?: true}]} = Chat.reply_missing_references()
    assert {:ok, [%{id: "session", room_id: @room, at: 10}]} = Chat.recent_agent_sessions(@agent)
  end

  test "counts open and completed work without exposing messages" do
    repo(
      all: fn query ->
        assert query.from.source == {"jidoka_chat_reply_work", nil}
        assert query.group_bys != []
        [{"pending", 2}, {"done", 4}]
      end
    )

    assert {:ok, [pending: 2, prepared: 0, published: 0, done: 4]} = Chat.reply_work_counts()

    repo(
      all: fn query ->
        assert query.limit.expr == 51
        assert length(query.wheres) == 1
        [%{id: @turn, status: "prepared"}]
      end
    )

    assert {:ok, [%{id: @turn, status: "prepared"}]} = Chat.inspect_reply_work(:failures)
    assert {:ok, [%{id: @turn}]} = Chat.inspect_reply_work({:room_id, @room})
  end

  defp notice(stage) do
    expect(PubSub, :broadcast, fn Jidoka.PubSub,
                                  "chat:turn_trace:" <> @turn,
                                  {:chat_trace_changed, @turn, ^stage} ->
      :ok
    end)

    expect(PubSub, :broadcast, fn Jidoka.PubSub, "chat:turn_traces", :chat_trace_changed ->
      :ok
    end)
  end

  defp room_notice do
    expect(Ash, :read, fn %Ash.Query{resource: Membership}, @opts -> {:ok, []} end)

    expect(PubSub, :broadcast, fn Jidoka.PubSub,
                                  "chat_turn:" <> @turn,
                                  {:chat_turn_changed, @room, @agent, @turn} ->
      :ok
    end)
  end

  defp transact do
    expect(Ash, :transact, fn [Room], operation ->
      case operation.() do
        {:ok, _} = result -> {:ok, result}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  defp record_event(stage, details \\ %{}) do
    repo(
      insert_all: fn TurnEvents, [event], [log: false] ->
        assert %{turn_id: @turn, stage: ^stage, details: ^details, payload: nil} = event
        {1, nil}
      end
    )
  end

  defp message(kind, actor, content, metadata \\ %{}) do
    Message.new(%{
      id: @trigger,
      room_id: @room,
      actor: %{kind: kind, id: actor},
      content: content,
      metadata: metadata
    })
  end

  defp record(message, sequence, thread \\ nil),
    do: %RoomMessage{
      id: message.id,
      room_id: message.room_id,
      sequence: sequence,
      thread_id: thread,
      payload: Message.to_map(message)
    }

  defp work(attrs \\ []),
    do:
      struct!(
        %ReplyWork{
          id: @turn,
          room_id: @room,
          agent_id: @agent,
          trigger_id: @trigger,
          scope: "timeline",
          sequence: 8,
          status: :pending
        },
        attrs
      )

  defp member(agent, policy),
    do: %Membership{principal_key: "agent:" <> agent, response_policy: policy}

  defp repo(callbacks) do
    Process.put({__MODULE__, :repo_callbacks}, Map.new(callbacks))
    stub(Storage, :repo, fn -> __MODULE__ end)
  end

  def insert_all("jidoka_chat_search", values), do: callbacks().index.(values)
  def exists?(query), do: callbacks().exists?.(query)
  def one(query), do: callbacks().one.(query)
  def all(query), do: callbacks().all.(query)
  def insert_all(resource, entries, opts), do: callbacks().insert_all.(resource, entries, opts)
  defp callbacks, do: Process.get({__MODULE__, :repo_callbacks})
end
