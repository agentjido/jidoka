defmodule Jidoka.Storage.TurnHistoryTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.Storage
  alias Jidoka.Storage.TurnHistory.{DuckDB, Postgres}

  @scope %{room_id: "room", agent_id: "operator"}
  @turn %{id: "turn", session_id: "session", agent_id: "operator", room_id: "room"}
  @backend if Storage.target() == :desktop, do: DuckDB, else: Postgres

  test "saves committed entries with their Turn and Session scope" do
    assert :ok = Storage.save_turn_history(@turn, [])

    entry = %{entry_id: "entry", sequence: 3, body: "Result"}

    expect(@backend, :save, fn [saved] ->
      assert saved == Map.merge(entry, Map.put(Map.delete(@turn, :id), :turn_id, @turn.id))
      :ok
    end)

    assert :ok = Storage.save_turn_history(@turn, [entry])
  end

  test "returns a literal excerpt and a cursor only when another search row exists" do
    options = %{terms: "[Éclair]", limit: 1, offset: 3}
    row = %{body: String.duplicate("x", 400) <> "[éclair]", sequence: 3}

    expect(@backend, :search, fn @scope, %{limit: 2} = query ->
      assert query == %{options | limit: 2}
      {:ok, [row, %{row | sequence: 4}]}
    end)

    assert {:ok, %{entries: [%{sequence: 3, excerpt: excerpt}], next_offset: 4}} =
             Storage.search_turn_history(@scope, options)

    assert excerpt == String.duplicate("x", 70) <> "[éclair]"

    expect(@backend, :search, fn @scope, _options -> {:ok, [row]} end)

    assert {:ok, %{entries: [%{excerpt: no_match}], next_offset: nil}} =
             Storage.search_turn_history(@scope, %{options | terms: "tool"})

    assert no_match == String.duplicate("x", 320)
  end

  test "pages bytes without cutting a UTF-8 character" do
    prefix = String.duplicate("a", 1_023)
    row = %{body: prefix <> "éclair", sequence: 3}
    options = %{session_id: "session", limit: 1, from_sequence: 3, text_offset: 0}

    expect(@backend, :read, fn @scope, %{limit: 2} = query ->
      assert query == %{options | limit: 2}
      {:ok, [row, %{row | sequence: 4}]}
    end)

    assert {:ok, %{entries: [%{text: ^prefix, next_text_offset: 1_023}], next_sequence: 4}} =
             Storage.read_turn_history(@scope, options)

    expect(@backend, :read, fn @scope, %{limit: 2, text_offset: 1_023} -> {:ok, [row]} end)

    assert {:ok, %{entries: [%{text: "éclair", next_text_offset: nil}], next_sequence: nil}} =
             Storage.read_turn_history(@scope, %{options | text_offset: 1_023})
  end
end
