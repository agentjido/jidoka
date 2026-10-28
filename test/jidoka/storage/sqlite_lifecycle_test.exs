defmodule Jidoka.Storage.SqliteLifecycleTest do
  use ExUnit.Case, async: false

  if Application.compile_env!(:jidoka, :storage).target == :desktop do
    alias Jido.Persistence.Ecto, as: JidoEcto
    alias Jidoka.Release.Backup
    alias JidokaTest.ActorFixture
    alias JidokaTest.ActorFixture.Actor
    alias JidokaTest.SqliteLifecycleRepo, as: LifecycleRepo

    setup do
      root =
        Path.join(
          System.tmp_dir!(),
          "jidoka-sqlite-lifecycle-#{System.unique_integer([:positive])}"
        )

      database = Path.join([root, "state", "jidoka.sqlite3"])
      backup = Path.join([root, "backups", "qualified.sqlite3"])
      File.mkdir_p!(Path.dirname(database))

      on_exit(fn ->
        stop_repo()
        File.rm_rf!(root)
      end)

      {:ok, root: root, database: database, backup: backup}
    end

    test "fresh install, restart, backup, restore, and checkpoint recovery", context do
      start_repo!(context.database)
      unload_packaged_migration()

      assert [
               20_261_006_001_904,
               20_261_027_210_942,
               20_261_027_215_223,
               20_261_027_231_900,
               20_261_028_000_755
             ] = migrate!()

      assert [] = migrate!()

      ActorFixture.seed!(LifecycleRepo)
      checkpoint_key = <<0, 10, 0, 11>>
      first_checkpoint = <<255, 0, 1, 0>>
      assert :ok = JidoEcto.put(checkpoint_key, first_checkpoint, repo: LifecycleRepo)

      stop_repo()
      start_repo!(context.database)

      assert LifecycleRepo.aggregate(Actor, :count) == 2
      assert {:ok, ^first_checkpoint} = JidoEcto.get(checkpoint_key, repo: LifecycleRepo)

      second_checkpoint = <<255, 0, 2, 0>>
      assert :ok = JidoEcto.put(checkpoint_key, second_checkpoint, repo: LifecycleRepo)

      assert {:ok, backup_manifest} =
               Backup.create(
                 repo: LifecycleRepo,
                 database: context.database,
                 destination: context.backup
               )

      assert backup_manifest.path == context.backup
      assert :ok = Backup.validate(context.backup)

      assert {:error, :repo_running} =
               Backup.restore(context.backup,
                 repo: LifecycleRepo,
                 database: context.database
               )

      LifecycleRepo.insert!(%Actor{
        id: "after-backup",
        name: "After Backup",
        description: "must not survive restore",
        definition: %{"schema" => %{}, "routes" => []},
        initial_state: %{},
        enabled: false,
        activation: :lazy,
        stream_version: 1,
        definition_version: 1,
        definition_status: :ready,
        inserted_at: DateTime.utc_now(),
        updated_at: DateTime.utc_now()
      })

      stop_repo()
      Process.sleep(50)

      File.write!(context.database <> "-wal", "stale wal")
      File.write!(context.database <> "-shm", "stale shm")
      assert File.exists?(context.database <> "-wal")
      assert File.exists?(context.database <> "-shm")

      assert {:ok, restore} =
               Backup.restore(context.backup,
                 repo: LifecycleRepo,
                 database: context.database
               )

      assert File.dir?(restore.quarantine)
      assert File.exists?(Path.join(restore.quarantine, "jidoka.sqlite3"))
      refute File.exists?(context.database <> "-wal")
      refute File.exists?(context.database <> "-shm")

      start_repo!(context.database)

      assert LifecycleRepo.aggregate(Actor, :count) == 2
      refute LifecycleRepo.get(Actor, "after-backup")
      assert {:ok, ^second_checkpoint} = JidoEcto.get(checkpoint_key, repo: LifecycleRepo)
      assert :ok = Backup.validate(context.database)
    end

    test "live WAL backup includes committed Actor and checkpoint values", context do
      start_repo!(context.database)
      unload_packaged_migration()

      assert [
               20_261_006_001_904,
               20_261_027_210_942,
               20_261_027_215_223,
               20_261_027_231_900,
               20_261_028_000_755
             ] = migrate!()

      assert %{rows: [["wal"]]} = sql!("PRAGMA journal_mode = WAL")
      assert %{rows: [[0]]} = sql!("PRAGMA wal_autocheckpoint = 0")

      assert %{rows: [[0, _log_frames, _checkpointed_frames]]} =
               sql!("PRAGMA wal_checkpoint(TRUNCATE)")

      checkpoint_key = <<0, 20, 0, 21>>
      checkpoint_value = <<255, 10, 0, 11>>
      actor_id = "live-wal-actor"

      LifecycleRepo.insert!(%Actor{
        id: actor_id,
        name: "Live WAL Actor",
        description: "committed while the Repo remains open",
        definition: %{"schema" => %{}, "routes" => []},
        initial_state: %{"source" => "wal"},
        enabled: false,
        activation: :lazy,
        stream_version: 1,
        definition_version: 1,
        definition_status: :ready,
        inserted_at: DateTime.utc_now(),
        updated_at: DateTime.utc_now()
      })

      assert :ok = JidoEcto.put(checkpoint_key, checkpoint_value, repo: LifecycleRepo)
      assert Process.whereis(LifecycleRepo)

      wal = context.database <> "-wal"
      assert File.exists?(wal)
      assert File.stat!(wal).size > 32

      main_only = Path.join(context.root, "main-file-only.sqlite3")
      File.cp!(context.database, main_only)

      assert nil ==
               sqlite_scalar(main_only, "SELECT name FROM jidoka_actors WHERE id = ?", [actor_id])

      assert nil ==
               sqlite_scalar(
                 main_only,
                 "SELECT value FROM jido_persistence_records WHERE key = ?",
                 [
                   {:blob, checkpoint_key}
                 ]
               )

      assert {:ok, _manifest} =
               Backup.create(
                 repo: LifecycleRepo,
                 database: context.database,
                 destination: context.backup
               )

      assert "Live WAL Actor" ==
               sqlite_scalar(context.backup, "SELECT name FROM jidoka_actors WHERE id = ?", [
                 actor_id
               ])

      assert checkpoint_value ==
               sqlite_scalar(
                 context.backup,
                 "SELECT value FROM jido_persistence_records WHERE key = ?",
                 [{:blob, checkpoint_key}]
               )
    end

    defp start_repo!(database) do
      config = [
        database: database,
        pool_size: 1,
        timeout: 15_000,
        default_transaction_mode: :immediate,
        busy_timeout: 20_000
      ]

      Application.put_env(:jidoka, LifecycleRepo, config)
      {:ok, pid} = LifecycleRepo.start_link()
      Process.unlink(pid)
      :ok
    end

    defp stop_repo do
      if pid = Process.whereis(LifecycleRepo), do: GenServer.stop(pid)
    end

    defp migrate! do
      Ecto.Migrator.run(
        LifecycleRepo,
        Application.app_dir(:jidoka, "priv/repo/sqlite/migrations"),
        :up,
        all: true
      )
    end

    defp sql!(statement), do: Ecto.Adapters.SQL.query!(LifecycleRepo, statement, [])

    defp sqlite_scalar(database, statement, params) do
      {:ok, connection} = Exqlite.Sqlite3.open(database, mode: :readonly)
      {:ok, prepared} = Exqlite.Sqlite3.prepare(connection, statement)

      try do
        :ok = Exqlite.Sqlite3.bind(prepared, params)

        case Exqlite.Sqlite3.step(connection, prepared) do
          {:row, [value]} -> value
          :done -> nil
        end
      after
        :ok = Exqlite.Sqlite3.release(connection, prepared)
        :ok = Exqlite.Sqlite3.close(connection)
      end
    end

    defp unload_packaged_migration do
      [
        Jidoka.Repo.Sqlite.Migrations.CreateJidokaActorPersistence,
        Jidoka.Repo.Sqlite.Migrations.CreateJidokaSessionsAndMessages,
        Jidoka.Repo.Sqlite.Migrations.AddProviderCredentials,
        Jidoka.Repo.Sqlite.Migrations.AddSingleUserAuthentication
      ]
      |> Enum.each(fn module ->
        :code.purge(module)
        :code.delete(module)
      end)

      :ok
    end
  else
    test "SQLite lifecycle qualification belongs to the Desktop artifact" do
      assert Jidoka.Storage.target() == :server
    end
  end
end
