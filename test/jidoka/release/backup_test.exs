defmodule Jidoka.Release.BackupTest do
  use Jidoka.StorageCase, async: false

  if Application.compile_env!(:jidoka, :storage).target == :desktop do
    alias Jidoka.Release.Backup
    alias JidokaTest.DefinitionFixtures

    defmodule EncryptedRepo do
      use Ecto.Repo,
        otp_app: :jidoka,
        adapter: Ecto.Adapters.Sediment
    end

    defmodule SQLiteRepo do
      use Ecto.Repo,
        otp_app: :jidoka,
        adapter: Ecto.Adapters.SQLite3
    end

    setup do
      root = Path.join(System.tmp_dir!(), "jidoka-backup-#{System.unique_integer([:positive])}")
      File.mkdir_p!(root)
      on_exit(fn -> File.rm_rf(root) end)
      {:ok, root: root}
    end

    test "a Turso checkpoint publishes a separately validated backup", %{root: root} do
      assert {:ok, _agent} =
               Jidoka.create_agent(DefinitionFixtures.document("backup-agent", "Backup"))

      destination = Path.join(root, "backup.sqlite3")

      assert {:ok, manifest} =
               Backup.create(
                 repo: Jidoka.Repo.Sqlite,
                 database: Jidoka.Storage.database_path(),
                 destination: destination
               )

      assert manifest.path == destination
      assert manifest.bytes > 0
      assert manifest.sha256 =~ ~r/^[a-f0-9]{64}$/
      assert :ok = Backup.validate(destination)

      assert {:error, :backup_exists} =
               Backup.create(
                 repo: Jidoka.Repo.Sqlite,
                 database: Jidoka.Storage.database_path(),
                 destination: destination
               )
    end

    test "low space stops backup before a file is published", %{root: root} do
      destination = Path.join(root, "no-space.sqlite3")

      assert {:error, {:insufficient_space, _required}} =
               Backup.create(
                 repo: Jidoka.Repo.Sqlite,
                 database: Jidoka.Storage.database_path(),
                 destination: destination,
                 available_bytes: 1
               )

      refute File.exists?(destination)
    end

    test "standard SQLite creates a validated VACUUM snapshot", %{root: root} do
      database = Path.join(root, "standard.sqlite3")
      destination = Path.join(root, "standard's-backup.sqlite3")

      Application.put_env(:jidoka, SQLiteRepo,
        database: database,
        pool_size: 1,
        journal_mode: :wal
      )

      on_exit(fn -> Application.delete_env(:jidoka, SQLiteRepo) end)
      start_supervised!(SQLiteRepo)

      assert [_ | _] =
               Ecto.Migrator.run(
                 SQLiteRepo,
                 Jidoka.Repo.Sqlite.migrations_path(),
                 :up,
                 all: true
               )

      assert {:ok, manifest} =
               Backup.create(
                 repo: SQLiteRepo,
                 database: database,
                 destination: destination
               )

      assert manifest.path == destination
      assert :ok = Backup.validate(destination, repo: SQLiteRepo)
    end

    test "restore refuses to run while the Jidoka application is running" do
      assert {:error, :application_running} = Backup.restore("not-read")
    end

    test "missing sources and running custom repos return stable errors", %{root: root} do
      missing_database = Path.join(root, "missing.sqlite3")
      destination = Path.join(root, "backup.sqlite3")

      assert {:error, :database_missing} =
               Backup.create(database: missing_database, destination: destination)

      assert {:error, :backup_missing} = Backup.validate(missing_database)

      repo = JidokaTest.RunningBackupRepo
      start_supervised!(%{id: repo, start: {Agent, :start_link, [fn -> nil end, [name: repo]]}})

      assert {:error, :repo_running} =
               Backup.restore(missing_database,
                 repo: repo,
                 database: Path.join(root, "restore.sqlite3")
               )
    end

    test "encrypted Turso backup stays encrypted and restores with the same key", %{root: root} do
      database = Path.join(root, "encrypted.sqlite3")
      destination = Path.join(root, "encrypted-backup.sqlite3")
      key = String.duplicate("12", 32)
      wrong_key = String.duplicate("34", 32)

      Application.put_env(:jidoka, EncryptedRepo,
        database: database,
        encryption: [cipher: "aegis256", key: key],
        experimental: [:index_method],
        pool_size: 1,
        default_transaction_mode: :immediate
      )

      on_exit(fn -> Application.delete_env(:jidoka, EncryptedRepo) end)
      start_supervised!(EncryptedRepo)

      migrated_versions =
        Ecto.Migrator.run(
          EncryptedRepo,
          Jidoka.Repo.Sqlite.migrations_path(),
          :up,
          all: true
        )

      assert [_ | _] = migrated_versions

      assert {:ok, manifest} =
               Backup.create(
                 repo: EncryptedRepo,
                 database: database,
                 destination: destination
               )

      assert manifest.path == destination
      refute String.starts_with?(File.read!(destination), "SQLite format 3")
      assert :ok = Backup.validate(destination, repo: EncryptedRepo)

      encrypted_backup = File.read!(destination)

      assert {:error, :invalid_backup} =
               Backup.validate(destination,
                 repo: EncryptedRepo,
                 encryption: [cipher: "aegis256", key: wrong_key]
               )

      assert File.read!(destination) == encrypted_backup

      assert :ok = stop_supervised(EncryptedRepo)
      File.write!(database, "damaged")

      assert {:ok, restored} =
               Backup.restore(destination, repo: EncryptedRepo, database: database)

      assert restored.database == database
      assert :ok = Backup.validate(database, repo: EncryptedRepo)

      start_supervised!(EncryptedRepo)

      expected_versions = Enum.map(migrated_versions, &[&1])

      assert %{rows: ^expected_versions} =
               Ecto.Adapters.SQL.query!(
                 EncryptedRepo,
                 "SELECT version FROM schema_migrations ORDER BY version",
                 []
               )
    end

    test "validation rejects a backup with only old Agent product tables", %{root: root} do
      backup = Path.join(root, "old-agent-schema.sqlite3")
      agent_table = "jidoka_" <> "agents"
      event_table = "jidoka_agent_" <> "events"
      {:ok, connection} = Exqlite.Sqlite3.open(backup)

      try do
        :ok = Exqlite.Sqlite3.execute(connection, "PRAGMA journal_mode = DELETE")

        :ok =
          Exqlite.Sqlite3.execute(
            connection,
            "CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, inserted_at TEXT)"
          )

        :ok =
          Exqlite.Sqlite3.execute(
            connection,
            "INSERT INTO schema_migrations (version, inserted_at) VALUES (1, '2026-10-05T00:00:00')"
          )

        :ok =
          Exqlite.Sqlite3.execute(
            connection,
            "CREATE TABLE #{agent_table} (id TEXT PRIMARY KEY, name TEXT NOT NULL)"
          )

        :ok =
          Exqlite.Sqlite3.execute(
            connection,
            "CREATE TABLE #{event_table} (id INTEGER PRIMARY KEY)"
          )

        :ok =
          Exqlite.Sqlite3.execute(
            connection,
            "CREATE TABLE jido_persistence_records (key BLOB PRIMARY KEY, value BLOB NOT NULL, write_token BLOB)"
          )
      after
        :ok = Exqlite.Sqlite3.close(connection)
      end

      assert {:error, :invalid_backup} = Backup.validate(backup)
    end

    test "validation rejects a database with retired Agent tables", %{root: root} do
      backup = Path.join(root, "old-agent-schema.sqlite3")
      {:ok, connection} = Exqlite.Sqlite3.open(backup)

      try do
        :ok =
          Exqlite.Sqlite3.execute(
            connection,
            "CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, inserted_at TEXT)"
          )

        :ok =
          Exqlite.Sqlite3.execute(
            connection,
            "INSERT INTO schema_migrations (version, inserted_at) VALUES (1, '2026-10-05T00:00:00')"
          )

        :ok =
          Exqlite.Sqlite3.execute(
            connection,
            "CREATE TABLE jidoka_agents (id TEXT PRIMARY KEY, name TEXT NOT NULL)"
          )

        :ok =
          Exqlite.Sqlite3.execute(
            connection,
            "CREATE TABLE jidoka_agent_events (id INTEGER PRIMARY KEY)"
          )

        :ok =
          Exqlite.Sqlite3.execute(
            connection,
            "CREATE TABLE jido_persistence_records (key BLOB PRIMARY KEY, value BLOB NOT NULL, write_token BLOB)"
          )
      after
        :ok = Exqlite.Sqlite3.close(connection)
      end

      assert {:error, :invalid_backup} = Backup.validate(backup)
      assert {:error, :invalid_backup} = Backup.validate(backup, validation: :migration_source)
    end

    test "restore validates staging and quarantines the replaced database", %{root: root} do
      assert {:ok, _agent} = Jidoka.create_agent(DefinitionFixtures.document("first", "First"))
      first = Path.join(root, "first.sqlite3")

      assert {:ok, _manifest} =
               Backup.create(
                 repo: Jidoka.Repo.Sqlite,
                 database: Jidoka.Storage.database_path(),
                 destination: first
               )

      assert {:ok, _agent} = Jidoka.create_agent(DefinitionFixtures.document("second", "Second"))
      current = Path.join(root, "current.sqlite3")

      assert {:ok, _manifest} =
               Backup.create(
                 repo: Jidoka.Repo.Sqlite,
                 database: Jidoka.Storage.database_path(),
                 destination: current
               )

      assert {:ok, result} =
               Backup.restore(first,
                 repo: Jidoka.NonRunningRepo,
                 database: current,
                 data_root: root
               )

      assert :ok = Backup.validate(current)
      assert File.dir?(result.quarantine)
      assert File.exists?(Path.join(result.quarantine, "current.sqlite3"))
      assert agent_count(current) == 1

      before_digest = result.source_sha256
      corrupt = Path.join(root, "corrupt.sqlite3")
      File.write!(corrupt, "not a database")

      assert {:error, :invalid_backup} =
               Backup.restore(corrupt,
                 repo: Jidoka.NonRunningRepo,
                 database: current,
                 data_root: root
               )

      assert Backup.manifest(current).sha256 == before_digest
    end

    defp agent_count(path) do
      {:ok, connection} = Exqlite.Sqlite3.open(path, mode: :readonly)

      {:ok, statement} =
        Exqlite.Sqlite3.prepare(
          connection,
          "SELECT count(*) FROM jidoka_agent_revision"
        )

      {:row, [count]} = Exqlite.Sqlite3.step(connection, statement)
      :ok = Exqlite.Sqlite3.release(connection, statement)
      :ok = Exqlite.Sqlite3.close(connection)
      count
    end
  else
    test "SQLite backup operations belong to the Desktop artifact" do
      assert Jidoka.Storage.target() == :server
    end
  end
end
