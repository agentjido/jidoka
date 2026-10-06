defmodule Jidoka.Data.SqliteBackupTest do
  use Jidoka.DataCase, async: false

  if Application.compile_env!(:jidoka, :storage).target == :desktop do
    alias Jidoka.Agents.Store
    alias Jidoka.Data.{DesktopLock, SqliteBackup}
    alias JidokaTest.AgentDocuments

    setup do
      root = Path.join(System.tmp_dir!(), "jidoka-backup-#{System.unique_integer([:positive])}")
      File.mkdir_p!(root)
      on_exit(fn -> File.rm_rf(root) end)
      {:ok, root: root}
    end

    test "VACUUM INTO publishes a separately validated backup", %{root: root} do
      assert {:ok, _agent} = Store.save(AgentDocuments.greeter("backup-agent", "Backup"))
      destination = Path.join(root, "backup.sqlite3")

      assert {:ok, manifest} =
               SqliteBackup.create(
                 repo: Jidoka.SqliteRepo,
                 database: DesktopLock.database_path(),
                 destination: destination
               )

      assert manifest.path == destination
      assert manifest.bytes > 0
      assert manifest.sha256 =~ ~r/^[a-f0-9]{64}$/
      assert :ok = SqliteBackup.validate(destination)

      assert {:error, :backup_exists} =
               SqliteBackup.create(
                 repo: Jidoka.SqliteRepo,
                 database: DesktopLock.database_path(),
                 destination: destination
               )
    end

    test "low space stops backup before a file is published", %{root: root} do
      destination = Path.join(root, "no-space.sqlite3")

      assert {:error, {:insufficient_space, _required}} =
               SqliteBackup.create(
                 repo: Jidoka.SqliteRepo,
                 database: DesktopLock.database_path(),
                 destination: destination,
                 available_bytes: 1
               )

      refute File.exists?(destination)
    end

    test "restore validates staging and quarantines the replaced database", %{root: root} do
      assert {:ok, _agent} = Store.save(AgentDocuments.greeter("first", "First"))
      first = Path.join(root, "first.sqlite3")

      assert {:ok, _manifest} =
               SqliteBackup.create(
                 repo: Jidoka.SqliteRepo,
                 database: DesktopLock.database_path(),
                 destination: first
               )

      assert {:ok, _agent} = Store.save(AgentDocuments.greeter("second", "Second"))
      current = Path.join(root, "current.sqlite3")

      assert {:ok, _manifest} =
               SqliteBackup.create(
                 repo: Jidoka.SqliteRepo,
                 database: DesktopLock.database_path(),
                 destination: current
               )

      assert {:ok, result} =
               SqliteBackup.restore(first,
                 repo: Jidoka.NonRunningRepo,
                 database: current,
                 root: root,
                 lock?: false
               )

      assert :ok = SqliteBackup.validate(current)
      assert File.dir?(result.quarantine)
      assert File.exists?(Path.join(result.quarantine, "current.sqlite3"))
      assert agent_count(current) == 1

      before_digest = result.source_sha256
      corrupt = Path.join(root, "corrupt.sqlite3")
      File.write!(corrupt, "not a database")

      assert {:error, :invalid_backup} =
               SqliteBackup.restore(corrupt,
                 repo: Jidoka.NonRunningRepo,
                 database: current,
                 root: root,
                 lock?: false
               )

      assert SqliteBackup.manifest(current).sha256 == before_digest
    end

    defp agent_count(path) do
      {:ok, connection} = Exqlite.Sqlite3.open(path, mode: :readonly)
      {:ok, statement} = Exqlite.Sqlite3.prepare(connection, "SELECT count(*) FROM jidoka_agents")
      {:row, [count]} = Exqlite.Sqlite3.step(connection, statement)
      :ok = Exqlite.Sqlite3.release(connection, statement)
      :ok = Exqlite.Sqlite3.close(connection)
      count
    end
  else
    test "SQLite backup operations belong to the Desktop artifact" do
      assert Jidoka.Data.target() == :server
    end
  end
end
