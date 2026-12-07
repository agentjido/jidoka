if Application.compile_env!(:jidoka, :storage).target == :desktop do
  defmodule Jidoka.Storage.TurnHistorySQLiteTest do
    use ExUnit.Case, async: false

    alias Jidoka.Storage
    alias Jidoka.Storage.TurnHistory
    alias Jidoka.Storage.TurnHistory.SQLite

    @moduletag :unit
    @moduletag :tmp_dir
    @pool __MODULE__
    @scope %{room_id: "room", agent_id: "operator"}
    @encryption [cipher: "aegis256", key: String.duplicate("01", 32)]

    setup_all do
      {:ok, _apps} = Application.ensure_all_started(:sediment)
      :ok
    end

    setup %{tmp_dir: root} do
      previous = Application.get_env(:jidoka, Jidoka.Repo.Sqlite)
      database = Path.join(root, "isolated.sqlite3")
      options = [database: database, encryption: @encryption]
      Application.put_env(:jidoka, Jidoka.Repo.Sqlite, options)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:jidoka, Jidoka.Repo.Sqlite, previous),
          else: Application.delete_env(:jidoka, Jidoka.Repo.Sqlite)
      end)

      [path | sidecars] = Storage.turn_history_files(database)
      %{database: database, path: path, sidecars: sidecars}
    end

    test "opens only the private history file and keeps committed entries after restart",
         context do
      start_pool!()

      assert {:error, :primary_unavailable} =
               SQLite.prepare(fn -> {:error, :primary_unavailable} end, @pool)

      assert :ok = SQLite.prepare(fn -> :ok end, @pool)
      assert :ok = SQLite.save([entry("first", 1)], @pool)
      assert :ok = stop_supervised(SQLite)

      refute File.exists?(context.database)
      assert %{mode: mode} = File.stat!(context.path)
      assert Bitwise.band(mode, 0o777) == 0o600

      for path <- [context.path | context.sidecars], File.exists?(path) do
        assert :nomatch = :binary.match(File.read!(path), "Éclair %_ token")
      end

      assert {:error, :history_unavailable} = SQLite.search(@scope, search("Éclair"), @pool)
      start_pool!()

      assert :ok = SQLite.prepare(fn -> flunk("must not requeue a ready index") end, @pool)
      assert {:ok, [%{entry_id: "first"}]} = SQLite.search(@scope, search("éclair %_"), @pool)
    end

    test "rolls back a failed write and saves a retried large Turn once" do
      start_pool!()

      first = entry("first", 1)
      second = entry("second", 2)
      duplicate_id = entry("first", 3)
      large_turn = Enum.map(3..253, &entry("entry-#{&1}", &1))
      assert :ok = SQLite.save([first], @pool)

      assert {:error, :history_unavailable} = SQLite.save([second, duplicate_id], @pool)

      assert {:error, :history_unavailable} =
               SQLite.save(large_turn ++ [duplicate_id |> Map.put(:sequence, 254)], @pool)

      assert {:ok, [%{entry_id: "first"}]} = SQLite.search(@scope, search("%_"), @pool)

      assert :ok = SQLite.save([second | large_turn], @pool)
      assert :ok = SQLite.save([second | large_turn], @pool)

      read = %{session_id: "session", from_sequence: 1, text_offset: 0, limit: 300}
      assert {:ok, rows} = SQLite.read(@scope, read, @pool)
      assert Enum.map(rows, & &1.sequence) == Enum.to_list(1..253)
      assert {:ok, []} = SQLite.read(%{@scope | agent_id: "other"}, read, @pool)

      assert {:ok, [%{entry_id: "first"}]} =
               SQLite.read(%{@scope | agent_id: nil}, %{read | text_offset: 3}, @pool)
    end

    test "room search scans recent entries and Agent search still finds older results" do
      start_pool!()
      count = TurnHistory.room_search_limit()
      old = %{entry("old", 0) | body: "older result"}
      recent = Enum.map(1..count, &entry("new-#{&1}", &1))
      assert :ok = SQLite.save([old | recent], @pool)

      room = %{@scope | agent_id: nil}
      assert {:ok, []} = SQLite.search(room, search("older result"), @pool)
      assert {:ok, [%{entry_id: "old"}]} = SQLite.search(@scope, search("older result"), @pool)
      assert {:ok, [%{sequence: ^count} | _]} = SQLite.search(room, search("token"), @pool)
    end

    defp start_pool!, do: start_supervised!({SQLite, name: @pool})

    defp search(terms), do: %{terms: terms, limit: 5, offset: 0}

    defp entry(id, seq) do
      Map.merge(@scope, %{
        entry_id: id,
        session_id: "session",
        turn_id: "turn",
        sequence: seq,
        at: seq,
        kind: "tool_result",
        name: "run_lua",
        body: "Éclair %_ token"
      })
    end
  end
end
