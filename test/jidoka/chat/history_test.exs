defmodule Jidoka.Chat.HistoryTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Chat.Message
  alias Jidoka.Chat.{Domain, History, Interaction, RoomMessage}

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
