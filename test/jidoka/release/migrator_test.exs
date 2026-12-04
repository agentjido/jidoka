defmodule Jidoka.Release.MigratorTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Release.Migrator

  test "release migration is idempotent for the selected target" do
    assert {:ok,
            %{
              target: target,
              pending_versions: [],
              migrated_versions: [],
              backup: nil
            }} = Migrator.run()

    assert target == Jidoka.Storage.target()
    assert :ok = Migrator.schema_check()
    assert %{target: ^target, pending_versions: []} = Migrator.run!()
  end

  test "schema checks return stable errors for malformed inputs" do
    assert {:error, {:schema_check_failed, :missing_migrations}} =
             Migrator.check_schema(migrations: fn -> [] end)

    assert {:error, {:schema_check_failed, :migrations}} =
             Migrator.check_schema(migrations: fn -> :invalid end)

    assert {:error, {:schema_check_failed, :unavailable}} =
             Migrator.check_schema(migrations: fn -> raise "not exposed" end)

    query = fn _repo, statement, [] ->
      if String.contains?(statement, "stream_version"),
        do: {:ok, %{rows: []}},
        else: {:error, :missing}
    end

    assert {:error, {:schema_check_failed, :required_tables}} =
             Migrator.check_schema(
               migrations: fn -> [{:up, 1, "current"}] end,
               query: query
             )
  end

  if Application.compile_env!(:jidoka, :storage).target == :desktop do
    test "schema checks reject a failed desktop integrity result" do
      query = fn repo, statement, params ->
        if statement == "PRAGMA quick_check",
          do: {:ok, %{rows: [["not-ok"]]}},
          else: Ecto.Adapters.SQL.query(repo, statement, params)
      end

      assert {:error, {:schema_check_failed, :integrity}} =
               Migrator.check_schema(query: query)
    end
  end

  test "raising migration entry points redact Repo startup failures" do
    assert_raise Jidoka.Release.Migrator.Error, "Jidoka migration failed", fn ->
      Migrator.run!(repo: JidokaTest.MissingMigrationRepo)
    end

    assert {:error, {:schema_check_failed, :repo_start}} =
             Migrator.schema_check(repo: JidokaTest.MissingMigrationRepo)
  end

  if Application.compile_env!(:jidoka, :storage).target == :desktop do
    alias Jidoka.Release.Backup
    alias JidokaTest.SqliteLifecycleRepo, as: LifecycleRepo

    setup do
      root =
        Path.join(
          System.tmp_dir!(),
          "jidoka-migrator-#{System.unique_integer([:positive])}"
        )

      database = Path.join([root, "state", "jidoka.sqlite3"])
      migration_path = Path.join(root, "migrations")
      backup = Path.join([root, "backups", "before-migration.sqlite3"])

      File.mkdir_p!(Path.dirname(database))
      File.mkdir_p!(migration_path)
      write_pending_migration!(migration_path)
      configure_repo(database)
      start_repo!()
      create_existing_schema!()
      stop_repo()

      on_exit(fn ->
        stop_repo()
        File.rm_rf!(root)
      end)

      {:ok, root: root, database: database, migration_path: migration_path, backup: backup}
    end

    test "pending migration creates and validates a backup before it changes data", context do
      runner = fn repo, path ->
        assert File.regular?(context.backup)
        assert :ok = Backup.validate(context.backup, validation: :migration_source)
        Ecto.Migrator.run(repo, path, :up, all: true)
      end

      assert {:ok,
              %{
                pending_versions: [20_261_007_000_000],
                migrated_versions: [20_261_007_000_000],
                backup: %{path: backup}
              }} = run_migrator(context, runner)

      assert backup == context.backup
      assert :ok = Backup.validate(backup, validation: :migration_source)

      start_repo!()

      assert %{rows: [["migrated"]]} =
               query!(
                 "SELECT migration_probe FROM jidoka_migration_probe WHERE id = 'existing-agent'"
               )
    end

    test "failed migration restores original rows and checkpoint bytes", context do
      original_checkpoint = <<0, 255, 7, 0>>
      changed_checkpoint = <<9, 9, 9>>

      start_repo!()

      query!(
        "INSERT INTO jido_persistence_records (key, value, write_token) VALUES (?, ?, ?)",
        [<<1, 0, 2>>, original_checkpoint, <<3>>]
      )

      stop_repo()

      runner = fn repo, _path ->
        assert File.regular?(context.backup)
        assert :ok = Backup.validate(context.backup, validation: :migration_source)

        Ecto.Adapters.SQL.query!(
          repo,
          "UPDATE jidoka_migration_probe SET name = 'changed' WHERE id = 'existing-agent'",
          []
        )

        Ecto.Adapters.SQL.query!(
          repo,
          "UPDATE jido_persistence_records SET value = ? WHERE key = ?",
          [changed_checkpoint, <<1, 0, 2>>]
        )

        {:error, :injected_migration_failure}
      end

      assert {:error,
              {:migration_failed_and_restored, :injected_migration_failure, backup_sha256}} =
               run_migrator(context, runner)

      assert backup_sha256 == Backup.manifest(context.backup).sha256

      start_repo!()

      assert %{rows: [["Original"]]} =
               query!("SELECT name FROM jidoka_migration_probe WHERE id = 'existing-agent'")

      assert %{rows: [[^original_checkpoint]]} =
               query!("SELECT value FROM jido_persistence_records WHERE key = ?", [<<1, 0, 2>>])
    end

    test "a completed legacy base migration reports reset required", _context do
      start_repo!()
      query!("CREATE TABLE jidoka_agents (id TEXT PRIMARY KEY)")

      assert {:error, {:schema_check_failed, :reset_required}} =
               Migrator.check_schema(
                 repo: LifecycleRepo,
                 migrations: fn -> [{:up, 1, "legacy_base"}] end
               )
    end

    test "backup and runner failures return stable migration results", context do
      assert {:error, {:backup_failed, {:insufficient_space, _required}}} =
               Migrator.run(
                 repo: LifecycleRepo,
                 database: context.database,
                 root: context.root,
                 migration_path: context.migration_path,
                 backup_destination: context.backup,
                 available_bytes: 1,
                 schema_check: fn -> :ok end
               )

      invalid_runner = fn _repo, _path -> :invalid end

      assert {:error,
              {:migration_failed_and_restored, {:invalid_migration_result, :invalid}, _digest}} =
               run_migrator(context, invalid_runner)
    end

    test "a missing backup reports both migration and restore failures", context do
      runner = fn _repo, _path ->
        File.rm!(context.backup)
        {:error, :migration_failed}
      end

      assert {:error, {:migration_and_restore_failed, :migration_failed, :backup_missing}} =
               run_migrator(context, runner)
    end

    defp run_migrator(context, runner) do
      Migrator.run(
        repo: LifecycleRepo,
        database: context.database,
        root: context.root,
        migration_path: context.migration_path,
        backup_destination: context.backup,
        available_bytes: 10_000_000,
        runner: runner,
        schema_check: fn -> :ok end
      )
    end

    defp configure_repo(database) do
      Application.put_env(:jidoka, LifecycleRepo,
        database: database,
        encryption: false,
        experimental: [:index_method],
        pool_size: 1,
        timeout: 15_000,
        default_transaction_mode: :immediate,
        busy_timeout: 20_000
      )
    end

    defp start_repo! do
      {:ok, pid} = LifecycleRepo.start_link()
      Process.unlink(pid)
      :ok
    end

    defp stop_repo do
      if pid = Process.whereis(LifecycleRepo), do: GenServer.stop(pid)
    end

    defp create_existing_schema! do
      query!("CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, inserted_at TEXT)")

      query!(
        "INSERT INTO schema_migrations (version, inserted_at) VALUES (1, '2026-10-05T00:00:00')"
      )

      query!(
        "CREATE TABLE jidoka_migration_probe (id TEXT PRIMARY KEY, name TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1)"
      )

      query!("CREATE TABLE jidoka_users (id TEXT PRIMARY KEY)")
      query!("CREATE TABLE jidoka_settings (id TEXT PRIMARY KEY)")

      query!(
        "CREATE TABLE jido_persistence_records (key BLOB PRIMARY KEY, value BLOB NOT NULL, write_token BLOB)"
      )

      query!(
        "INSERT INTO jidoka_migration_probe (id, name) VALUES ('existing-agent', 'Original')"
      )
    end

    defp query!(statement, params \\ []) do
      Ecto.Adapters.SQL.query!(LifecycleRepo, statement, params)
    end

    defp write_pending_migration!(path) do
      File.write!(
        Path.join(path, "20261007000000_add_migrator_probe.exs"),
        """
        defmodule JidokaTest.Migrations.AddMigratorProbe do
          use Ecto.Migration

          def up do
            alter table(:jidoka_migration_probe) do
              add :migration_probe, :text
            end

            execute "UPDATE jidoka_migration_probe SET migration_probe = 'migrated'"
          end

          def down do
            alter table(:jidoka_migration_probe) do
              remove :migration_probe
            end
          end
        end
        """
      )
    end
  end
end
