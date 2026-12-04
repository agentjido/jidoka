Mimic.copy(Ecto.Adapters.SQL)

defmodule Jidoka.Chat.SearchUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Ecto.Adapters.SQL
  alias Jido.Chat.Message
  alias Jidoka.Chat.Search
  alias Jidoka.Storage

  @moduletag :unit
  @room "room_review"
  @since ~U[2026-12-01 08:00:00Z]

  test "binds normalized words and filters, and a cursor can resume only the same search" do
    repo = Storage.repo()
    since = DateTime.to_unix(@since, :millisecond)
    until_ms = since + 1_000

    expected_words =
      if Storage.target() == :desktop, do: ~s(["café","review"]), else: "café review"

    options = [
      thread_id: "root",
      author: {:agent, "reviewer"},
      since: @since,
      until: until_ms,
      limit: 1
    ]

    for {cursor, rows} <- [{nil, [row(9, :map), row(7, :json)]}, {9, [row(7, :json)]}] do
      expect(SQL, :query, fn ^repo, query, args ->
        assert query =~ "ORDER BY"

        assert args == [
                 expected_words,
                 @room,
                 "root",
                 "agent:reviewer",
                 since,
                 until_ms,
                 cursor,
                 2
               ]

        {:ok, %{rows: rows}}
      end)
    end

    assert {:ok,
            %{messages: [%{sequence: 9, text: "Review item 9", thread_id: "root"}], next: next}} =
             Search.read(@room, "Café, REVIEW café!", options)

    assert is_binary(next)

    assert {:ok,
            %{messages: [%{sequence: 7, text: "Review item 7", thread_id: "root"}], next: nil}} =
             Search.read(@room, "café review", Keyword.put(options, :before, next))

    for {room, words, changed} <- [
          {"room_other", "café review", options},
          {@room, "other", options},
          {@room, "café review", Keyword.put(options, :author, "different")}
        ] do
      assert {:error, :invalid_history_cursor} =
               Search.read(room, words, Keyword.put(changed, :before, next))
    end
  end

  test "rejects malformed terms, option scopes, and time ranges before querying" do
    reject(&SQL.query/3)

    for {term, opts} <- [
          {"***", []},
          {<<255>>, []},
          {Enum.map_join(1..13, " ", &to_string/1), []},
          {"review", [limit: 21]},
          {"review", [thread_id: ""]},
          {"review", [since: 100, until: 100]},
          {"review", [since: "last-week"]},
          {"review", [before: "%%%"]},
          {"review", [after: "other"]}
        ] do
      assert {:error, reason} = Search.read(@room, term, opts)
      assert reason == if(opts[:before], do: :invalid_history_cursor, else: :invalid_chat_search)
    end
  end

  test "maps a driver exception value to a Chat storage error" do
    expect(SQL, :query, fn _repo, _sql, [_words, @room, nil, nil, nil, nil, nil, 11] ->
      {:error, %DBConnection.ConnectionError{message: "internal detail"}}
    end)

    assert {:error, :chat_storage_error} = Search.read(@room, "review", [])
  end

  defp row(sequence, encoding) do
    id = "post-#{sequence}"

    message =
      Message.new(%{
        id: id,
        room_id: @room,
        actor: %{kind: :agent, id: "reviewer"},
        content: "Review item #{sequence}"
      })

    payload = Message.to_map(message)
    payload = if encoding == :json, do: Jason.encode!(payload), else: payload

    [id, sequence, "root", "root", payload]
  end
end
