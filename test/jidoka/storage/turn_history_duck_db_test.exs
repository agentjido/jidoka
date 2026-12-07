defmodule Jidoka.Storage.TurnHistoryDuckDBTest do
  use ExUnit.Case, async: false

  alias Jidoka.Storage

  @moduletag :unit
  @moduletag :tmp_dir
  if Storage.target() == :desktop do
    alias Jidoka.Storage.TurnHistory.DuckDB

    @scope %{room_id: "room", agent_id: "operator"}

    setup %{tmp_dir: root} do
      previous = Application.fetch_env!(:jidoka, Jidoka.Repo.Sqlite)
      options = [database: Path.join(root, "isolated.sqlite3"), encryption: false]
      Application.put_env(:jidoka, Jidoka.Repo.Sqlite, Keyword.merge(previous, options))
      on_exit(fn -> Application.put_env(:jidoka, Jidoka.Repo.Sqlite, previous) end)
      :ok
    end

    test "rolls back a failed batch and keeps previous commits readable" do
      pid =
        start_supervised!(%{
          id: DuckDB,
          start: {GenServer, :start_link, [DuckDB, []]},
          restart: :temporary
        })

      assert {:ok, true} = GenServer.call(pid, :rebuild_required?)
      assert :ok = GenServer.call(pid, :finish_rebuild)
      assert {:ok, false} = GenServer.call(pid, :rebuild_required?)

      first = entry("first", 1)
      second = entry("second", 2)
      duplicate_id = entry("first", 3)

      assert :ok = GenServer.call(pid, {:save, [first]})
      assert :ok = GenServer.call(pid, {:save, [first]})
      assert {:error, :history_unavailable} = GenServer.call(pid, {:save, [second, duplicate_id]})

      query = %{terms: "éclair", limit: 5, offset: 0}
      assert {:ok, [%{entry_id: "first"}]} = GenServer.call(pid, {:search, @scope, query})

      read = %{session_id: "session", from_sequence: 1, text_offset: 3, limit: 5}
      assert {:ok, [%{entry_id: "first"}]} = GenServer.call(pid, {:read, @scope, read})
      assert {:ok, []} = GenServer.call(pid, {:read, %{@scope | agent_id: "other"}, read})

      assert :ok = GenServer.stop(pid)
    end

    test "reports invalid encryption configuration and can open the file on retry" do
      options = Application.fetch_env!(:jidoka, Jidoka.Repo.Sqlite)
      Application.put_env(:jidoka, Jidoka.Repo.Sqlite, Keyword.put(options, :encryption, []))

      pid =
        start_supervised!(%{
          id: DuckDB,
          start: {GenServer, :start_link, [DuckDB, []]},
          restart: :temporary
        })

      assert {:error, :history_unavailable} = GenServer.call(pid, :rebuild_required?)

      encrypted = Keyword.put(options, :encryption, key: "test-encryption-key")
      Application.put_env(:jidoka, Jidoka.Repo.Sqlite, encrypted)
      assert {:ok, true} = GenServer.call(pid, :rebuild_required?)
      assert :ok = GenServer.call(pid, {:save, [entry("first", 1)]})

      [path | _] = Storage.turn_history_files(Keyword.fetch!(options, :database))
      assert :nomatch = :binary.match(File.read!(path), "Éclair")
      assert :ok = GenServer.stop(pid)
    end

    defp entry(id, seq) do
      Map.merge(@scope, %{
        entry_id: id,
        session_id: "session",
        turn_id: "turn",
        sequence: seq,
        at: seq,
        kind: "tool_result",
        name: "run_lua",
        body: "Éclair"
      })
    end
  end
end
