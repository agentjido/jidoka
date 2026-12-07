defmodule Jidoka.Storage.TurnHistoryPostgresTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.Storage
  alias Jidoka.Storage.TurnHistory.Postgres

  @scope %{room_id: "room", agent_id: "operator"}

  test "uses the migrated Server index and binds the query scope and cursors" do
    repo = Storage.repo()
    assert :ok = Postgres.prepare(fn -> flunk("Server does not rebuild its index") end)

    entry = %{entry_id: "entry", session_id: "session", sequence: 3, body: "Result"}

    expect(repo, :insert_all, fn "jidoka_history_entries",
                                 [^entry],
                                 [
                                   on_conflict: :nothing,
                                   conflict_target: [:session_id, :sequence],
                                   log: false
                                 ] ->
      {1, nil}
    end)

    assert :ok = Postgres.save([entry])

    expect(Ecto.Adapters.SQL, :query, fn ^repo,
                                         sql,
                                         ["room", "%result_", 2, 3, "operator"],
                                         opts ->
      assert sql =~ "strpos"
      assert sql =~ "room_id = $1"
      assert sql =~ "agent_id = $5"
      assert sql =~ "LIMIT $3 OFFSET $4"
      assert opts == [log: false, timeout: 1_500]

      {:ok,
       %{
         rows: [["entry", "operator", "session", "turn", 3, 7, "tool_result", "lookup", "Result"]]
       }}
    end)

    assert {:ok, [%{entry_id: "entry", body: "Result", sequence: 3}]} =
             Postgres.search(@scope, %{terms: "%result_", limit: 2, offset: 3})

    read = %{session_id: "session", from_sequence: 3, text_offset: 10, limit: 2}

    expect(Ecto.Adapters.SQL, :query, fn ^repo,
                                         sql,
                                         ["room", "session", 3, 10, 2, "operator"],
                                         _opts ->
      assert sql =~ "session_id = $2"
      assert sql =~ "sequence >= $3"
      assert sql =~ "agent_id = $6"
      {:error, :connection_lost}
    end)

    assert {:error, :history_unavailable} = Postgres.read(@scope, read)
  end

  test "limits room-wide search to recent entries and reads older entries by Session" do
    repo = Storage.repo()
    scope = %{@scope | agent_id: nil}

    expect(Ecto.Adapters.SQL, :query, fn ^repo, sql, ["room", "result", 2, 0], _opts ->
      assert sql =~ "ORDER BY at DESC, entry_id\nLIMIT 2000"
      assert sql =~ "AS history"
      refute sql =~ "agent_id ="
      {:ok, %{rows: []}}
    end)

    assert {:ok, []} = Postgres.search(scope, %{terms: "result", limit: 2, offset: 0})

    expect(Ecto.Adapters.SQL, :query, fn ^repo, sql, ["room", "session", 0, 0, 2], _opts ->
      refute sql =~ "agent_id ="
      {:ok, %{rows: []}}
    end)

    assert {:ok, []} =
             Postgres.read(scope, %{
               session_id: "session",
               from_sequence: 0,
               text_offset: 0,
               limit: 2
             })
  end

  test "maps a write outage to an index error so work can retry" do
    expect(Storage.repo(), :insert_all, fn _table, _entries, _opts ->
      raise DBConnection.ConnectionError, message: "test outage"
    end)

    assert {:error, :history_unavailable} = Postgres.save([%{entry_id: "entry"}])
  end
end
