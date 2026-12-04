defmodule Jidoka.Chat.HistoryTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Chat.Message
  alias Jidoka.Chat.{Domain, History, Interaction, MessageMention, RoomMessage, Summary}

  @room "review"
  @viewer "human:owner"

  test "rejects invalid queries and cursors before reading transcript data" do
    assert {:error, :invalid_history_query} = History.read(@room, @viewer, :everything)

    assert {:error, :invalid_history_query} =
             History.read(@room, @viewer, {:room, [room: "other"]})

    assert {:error, :invalid_history_query} = History.read(@room, @viewer, {:threads, [mine: 1]})
    assert {:error, :invalid_limit} = History.read(@room, @viewer, {:timeline, [limit: 51]})

    for opts <- [[after: "?"], [before: :invalid], [before: "a", after: "b"]] do
      assert {:error, :invalid_history_cursor} = History.read(@room, @viewer, {:timeline, opts})
    end
  end

  test "rejects a room or timeline cursor used in a different scope" do
    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage}, _opts ->
      {:ok, [record("later", 2, "Later"), record("earlier", 1, "Earlier")]}
    end)

    assert {:ok, %{next: cursor}} = History.read(@room, @viewer, {:timeline, [limit: 1]})
    assert is_binary(cursor)

    assert {:error, :invalid_history_cursor} =
             History.read("other", @viewer, {:timeline, [before: cursor]})

    assert {:error, :invalid_history_cursor} =
             History.read(@room, @viewer, {:room, [before: cursor]})
  end

  test "presents full messages and bounded excerpts without breaking UTF-8" do
    text = String.duplicate("x", 999) <> "é tail"
    record = record("post", 4, text)
    record = %{record | thread_id: "root", reply_to_id: "parent"}

    expect(Ash, :read_one, 2, fn %Ash.Query{resource: RoomMessage}, opts ->
      assert opts == [domain: Domain, authorize?: false]
      {:ok, record}
    end)

    assert {:ok, %Message{thread_id: "root", reply_to_id: "parent"}} =
             History.read(@room, @viewer, {:message, "post"})

    assert {:ok,
            %{
              text: ^text,
              truncated?: false,
              timestamp: "2026-12-04T12:30:00.000Z",
              author: %{kind: :agent, id: "reviewer"},
              attachments: []
            }} = History.read(@room, @viewer, {:message_view, "post"})

    assert %{text: prefix, truncated?: true} = History.search_excerpt(record)
    assert prefix == String.duplicate("x", 999)
  end

  test "gives an Agent card its own field in history views" do
    content =
      Interaction.content(
        ~s(Report ready.\n```jidoka-card\n{"kind":"summary","title":"Report","body":"Two items."}\n```),
        @viewer
      )

    assert %{
             text: "Report ready.",
             interaction: %{"kind" => "summary", "title" => "Report", "recipient" => @viewer}
           } = History.search_excerpt(record("summary", 1, content))
  end

  test "maps missing messages and read failures to stable results" do
    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, _opts -> {:ok, nil} end)
    assert {:error, :message_not_found} = History.read(@room, @viewer, {:message, "missing"})

    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, _opts ->
      {:error, :database_unavailable}
    end)

    assert {:error, :chat_storage_error} = History.read(@room, @viewer, {:message_view, "known"})
  end

  test "uses the last room sequence for an empty forward page" do
    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage, sort: [sequence: :desc]}, _opts ->
      {:ok, [record("newest", 6, "Latest")]}
    end)

    assert {:ok, %{messages: [%{id: "newest"}], resume: resume, next: nil}} =
             History.read(@room, @viewer, {:room, []})

    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage, sort: [sequence: :asc]}, _opts ->
      {:ok, []}
    end)

    assert {:ok, %{messages: [], resume: ^resume, next: nil, direction: :after}} =
             History.read(@room, @viewer, {:room, [after: resume]})

    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage}, _opts -> {:ok, []} end)
    assert {:ok, %{messages: [], resume: empty}} = History.read(@room, @viewer, {:room, []})
    refute empty == resume
  end

  test "a message window reads both sides of its anchor in thread order" do
    root = record("root", 1, "Topic")
    anchor = %{record("anchor", 4, "Middle") | thread_id: root.id}
    earlier = %{record("earlier", 3, "Before") | thread_id: root.id}
    later = %{record("later", 5, "After") | thread_id: root.id}

    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, _opts -> {:ok, anchor} end)

    expect(Ash, :read, 2, fn
      %Ash.Query{resource: RoomMessage, filter: filter, limit: 2, sort: [sequence: :desc]},
      _opts ->
        assert inspect(filter) =~ root.id
        {:ok, [earlier]}

      %Ash.Query{resource: RoomMessage, filter: filter, limit: 2, sort: [sequence: :asc]},
      _opts ->
        assert inspect(filter) =~ root.id
        {:ok, [later]}
    end)

    assert {:ok,
            %{
              anchor: %{id: "anchor"},
              before: %{messages: [%{id: "earlier"}]},
              after: %{messages: [%{id: "later"}]}
            }} =
             History.read(@room, @viewer, {:window, anchor.id, [limit: 1]})
  end

  test "thread listing paginates by activity and exposes each root's reply count" do
    newest = %{
      record("active", 1, "First topic")
      | thread_reply_count: 3,
        thread_activity_sequence: 9
    }

    older = %{
      record("older", 2, "Second topic")
      | thread_reply_count: 1,
        thread_activity_sequence: 4
    }

    expect(Ash, :read, fn %Ash.Query{
                            resource: RoomMessage,
                            limit: 2,
                            sort: [thread_activity_sequence: :desc]
                          },
                          _opts ->
      {:ok, [newest, older]}
    end)

    assert {:ok,
            %{threads: [%{id: "active", reply_count: 3, last_activity_sequence: 9}], next: next}} =
             History.read(@room, @viewer, {:threads, [limit: 1, mine: true]})

    expect(Ash, :read, fn %Ash.Query{
                            resource: RoomMessage,
                            filter: filter,
                            sort: [thread_activity_sequence: :desc]
                          },
                          _opts ->
      assert inspect(filter) =~ ~r/thread_activity_sequence < (?:\e\[\d+m)?9/
      {:ok, [older]}
    end)

    assert {:ok, %{threads: [%{id: "older"}], next: nil}} =
             History.read(@room, @viewer, {:threads, [limit: 1, mine: true, before: next]})

    expect(Ash, :read, fn %Ash.Query{
                            resource: RoomMessage,
                            sort: [thread_activity_sequence: :desc]
                          },
                          _opts ->
      {:ok, [older]}
    end)

    assert {:ok, %{threads: [%{id: "older"}]}} = History.read(@room, @viewer, {:threads, []})
  end

  test "a reply inherits the root and recipient from its parent" do
    root = record("root", 1, "Topic")

    parent = %{
      record("question", 2, "Question")
      | thread_id: root.id,
        author_key: "agent:reviewer"
    }

    reply =
      Message.new(%{
        id: "answer",
        room_id: @room,
        actor: %{kind: :human, id: "owner"},
        content: "Answer",
        reply_to_id: parent.id
      })

    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, _opts -> {:ok, parent} end)
    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, _opts -> {:ok, root} end)

    assert {:ok,
            %{thread_id: "root", reply_to_id: "question", reply_author_key: "agent:reviewer"}} =
             History.reply_links(reply)

    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, _opts -> {:ok, parent} end)

    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, _opts ->
      {:ok, record("other", 3, "Other topic")}
    end)

    assert {:error, :invalid_reply} = History.reply_links(%{reply | thread_id: "other"})

    expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, _opts -> {:ok, nil} end)
    assert {:error, :thread_not_found} = History.read(@room, @viewer, {:thread, "missing", []})
  end

  test "an activity page can show only thread replies, authored messages, or mentions" do
    root = record("root", 1, "Topic")
    item = %{record("answer", 2, "Answer") | thread_id: root.id}

    for {kind, resource} <- [
          authored: RoomMessage,
          replies: RoomMessage,
          mentions: MessageMention
        ] do
      expect(Ash, :read_one, fn %Ash.Query{resource: RoomMessage}, _opts -> {:ok, root} end)

      expect(Ash, :read, fn %Ash.Query{resource: ^resource, filter: filter}, _opts ->
        assert inspect(filter) =~ root.id
        assert inspect(filter) =~ @viewer

        if resource == MessageMention,
          do: {:ok, [%MessageMention{message: item}]},
          else: {:ok, [item]}
      end)

      assert {:ok, %{messages: [%{id: "answer", thread_id: "root"}], next: nil}} =
               History.read(@room, @viewer, {:activity, kind, [thread_id: root.id]})
    end
  end

  test "context retains anchors, gives priority to relevant messages, and bounds the excerpt" do
    root = record("root", 1, "Topic")
    parent = %{record("question", 2, "Question") | thread_id: root.id}
    trigger = %{record("trigger", 8, "This turn") | thread_id: root.id, reply_to_id: parent.id}
    priority = %{record("priority", 4, "Important") | thread_id: root.id}
    padded = %{record("padded", 6, String.duplicate("x", 1001)) | thread_id: root.id}
    summary = %Summary{revision: 1, text: "Earlier notes", first_sequence: 1, last_sequence: 3}

    expect(Ash, :read_one, 4, fn
      %Ash.Query{resource: RoomMessage, filter: filter}, _opts ->
        {:ok,
         Enum.find([trigger, parent, root], &(inspect(filter) =~ "id == " <> inspect(&1.id)))}

      %Ash.Query{resource: Summary}, _opts ->
        {:ok, summary}
    end)

    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage, limit: 21}, _opts ->
      {:ok, [padded, priority, parent]}
    end)

    expect(Ash, :read, fn %Ash.Query{resource: MessageMention, limit: 20}, _opts ->
      {:ok, [%MessageMention{message: priority}]}
    end)

    expect(Ash, :read, 2, fn %Ash.Query{resource: RoomMessage, limit: 20}, _opts ->
      {:ok, [parent]}
    end)

    assert {:ok,
            %{
              thread_id: "root",
              trigger: %{id: "trigger"},
              summary: %{text: "Earlier notes"},
              history: history,
              omitted?: true
            }} =
             History.read(@room, @viewer, {:context, trigger.id})

    assert Enum.map(history, & &1.id) == ["root", "question", "priority", "padded"]
    assert %{truncated?: true, text: text} = List.last(history)
    assert byte_size(text) == 1_000
  end

  test "mentions are typed, unique, and bounded" do
    valid = %{"kind" => "agent", "id" => "agent-1"}
    invalid = %{"kind" => "untrusted", "id" => "target"}
    late = %{"kind" => "human", "id" => "outside-limit"}
    values = [valid, valid | List.duplicate(invalid, 48)] ++ [late]

    assert History.mentions(%{"metadata" => %{"mentions" => values}}) == ["agent:agent-1"]
    assert History.mentions(%{"metadata" => %{"mentions" => "unsupported"}}) == []
  end

  defp record(id, sequence, content) do
    message =
      Message.new(%{
        id: id,
        room_id: @room,
        actor: %{kind: :agent, id: "reviewer"},
        content: content
      })

    %RoomMessage{
      id: id,
      room_id: @room,
      sequence: sequence,
      occurred_at_ms: DateTime.to_unix(~U[2026-12-04 12:30:00Z], :millisecond),
      payload: Message.to_map(message)
    }
  end
end
