defmodule Jidoka.Data.SqliteLifecycleTest do
  use ExUnit.Case, async: false

  if Application.compile_env!(:jidoka, :storage).target == :desktop do
    alias Jido.Persistence.Ecto, as: JidoEcto
    alias Jidoka.Data.SqliteBackup
    alias JidokaTest.PreAshFixture
    alias JidokaTest.PreAshFixture.Agent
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

      assert [202_610_060_019_04] = migrate!()
      assert [] = migrate!()

      PreAshFixture.seed!(LifecycleRepo)
      checkpoint_key = <<0, 10, 0, 11>>
      first_checkpoint = <<255, 0, 1, 0>>
      assert :ok = JidoEcto.put(checkpoint_key, first_checkpoint, repo: LifecycleRepo)

      stop_repo()
      start_repo!(context.database)

      assert LifecycleRepo.aggregate(Agent, :count) == 2
      assert {:ok, ^first_checkpoint} = JidoEcto.get(checkpoint_key, repo: LifecycleRepo)

      second_checkpoint = <<255, 0, 2, 0>>
      assert :ok = JidoEcto.put(checkpoint_key, second_checkpoint, repo: LifecycleRepo)

      assert {:ok, backup_manifest} =
               SqliteBackup.create(
                 repo: LifecycleRepo,
                 database: context.database,
                 destination: context.backup
               )

      assert backup_manifest.path == context.backup
      assert :ok = SqliteBackup.validate(context.backup)

      LifecycleRepo.insert!(%Agent{
        id: "after-backup",
        name: "After Backup",
        description: "must not survive restore",
        definition: %{"schema" => %{}, "routes" => []},
        initial_state: %{},
        enabled: false,
        activation: :lazy,
        version: 1,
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
               SqliteBackup.restore(context.backup,
                 repo: LifecycleRepo,
                 database: context.database,
                 root: context.root,
                 lock?: false
               )

      assert File.dir?(restore.quarantine)
      assert File.exists?(Path.join(restore.quarantine, "jidoka.sqlite3"))
      refute File.exists?(context.database <> "-wal")
      refute File.exists?(context.database <> "-shm")

      start_repo!(context.database)

      assert LifecycleRepo.aggregate(Agent, :count) == 2
      refute LifecycleRepo.get(Agent, "after-backup")
      assert {:ok, ^second_checkpoint} = JidoEcto.get(checkpoint_key, repo: LifecycleRepo)
      assert :ok = SqliteBackup.validate(context.database)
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
        Application.app_dir(:jidoka, "priv/sqlite_repo/migrations"),
        :up,
        all: true
      )
    end

    defp unload_packaged_migration do
      module = Jidoka.SqliteRepo.Migrations.CreateJidokaPersistence
      :code.purge(module)
      :code.delete(module)
      :ok
    end
  else
    test "SQLite lifecycle qualification belongs to the Desktop artifact" do
      assert Jidoka.Data.target() == :server
    end
  end
end
