defmodule Jidoka.Storage.SqliteLifecycleTest do
  use ExUnit.Case, async: false

  if Application.compile_env!(:jidoka, :storage).target == :desktop do
    alias Jidoka.Release.Backup
    alias JidokaTest.AgentFixture
    alias JidokaTest.AgentFixture.Agent
    alias JidokaTest.SqliteLifecycleRepo, as: LifecycleRepo

    @migration_versions [
      20_261_031_143_257,
      20_261_031_221_925,
      20_261_031_233_524,
      20_261_114_174_810,
      20_261_114_185_814,
      20_261_114_193_714,
      20_261_114_194_217,
      20_261_114_194_518,
      20_261_114_202_801,
      20_261_114_204_244,
      20_261_114_205_921,
      20_261_114_211_326
    ]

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

      assert @migration_versions = migrate!()

      assert [] = migrate!()

      AgentFixture.seed!(LifecycleRepo)
      checkpoint_key = <<0, 10, 0, 11>>
      first_checkpoint = <<255, 0, 1, 0>>
      assert :ok = put_checkpoint(checkpoint_key, first_checkpoint)

      stop_repo()
      start_repo!(context.database)

      assert LifecycleRepo.aggregate(Agent, :count) == 2
      assert {:ok, ^first_checkpoint} = get_checkpoint(checkpoint_key)

      second_checkpoint = <<255, 0, 2, 0>>
      assert :ok = put_checkpoint(checkpoint_key, second_checkpoint)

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

      LifecycleRepo.insert!(%Agent{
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

      assert LifecycleRepo.aggregate(Agent, :count) == 2
      refute LifecycleRepo.get(Agent, "after-backup")
      assert {:ok, ^second_checkpoint} = get_checkpoint(checkpoint_key)
      assert :ok = Backup.validate(context.database)
    end

    test "live Turso backup includes committed Agent and checkpoint values", context do
      start_repo!(context.database)
      unload_packaged_migration()

      assert @migration_versions = migrate!()

      checkpoint_key = <<0, 20, 0, 21>>
      checkpoint_value = <<255, 10, 0, 11>>
      agent_id = "live-wal-agent"

      LifecycleRepo.insert!(%Agent{
        id: agent_id,
        name: "Live WAL Agent",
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

      assert :ok = put_checkpoint(checkpoint_key, checkpoint_value)
      assert Process.whereis(LifecycleRepo)

      assert {:ok, _manifest} =
               Backup.create(
                 repo: LifecycleRepo,
                 database: context.database,
                 destination: context.backup
               )

      assert "Live WAL Agent" ==
               sqlite_scalar(context.backup, "SELECT name FROM jidoka_agents WHERE id = ?", [
                 agent_id
               ])

      assert checkpoint_value ==
               sqlite_scalar(
                 context.backup,
                 "SELECT value FROM jido_persistence_records WHERE key = ?",
                 [{:blob, checkpoint_key}]
               )
    end

    test "initial schema permits normal users and only one node owner", context do
      start_repo!(context.database)
      unload_packaged_migration()

      assert @migration_versions = migrate!()

      query!(
        """
        INSERT INTO jidoka_users
          (id, node_owner, email, name, hashed_password, inserted_at, updated_at)
        VALUES
          (?, 1, ?, 'Node Owner', 'hash', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP),
          (?, 0, ?, 'First Member', 'hash', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP),
          (?, 0, ?, 'Second Member', 'hash', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
        """,
        [
          "node-owner",
          "node-owner@example.test",
          "first-member",
          "first-member@example.test",
          "second-member",
          "second-member@example.test"
        ]
      )

      assert {:error, _reason} =
               Ecto.Adapters.SQL.query(
                 LifecycleRepo,
                 """
                 INSERT INTO jidoka_users
                   (id, node_owner, email, name, hashed_password, inserted_at, updated_at)
                 VALUES
                   (?, 1, ?, 'Second Owner', 'hash', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
                 """,
                 ["second-owner", "second-owner@example.test"]
               )

      assert [[1]] = query!("SELECT count(*) FROM jidoka_users WHERE node_owner = 1").rows
      assert [[2]] = query!("SELECT count(*) FROM jidoka_users WHERE node_owner = 0").rows
    end

    test "Timer run migration preserves saved approval rows", context do
      start_repo!(context.database)
      unload_packaged_migration()

      prior_versions = Enum.drop(@migration_versions, -1)
      assert migrate_to!(List.last(prior_versions)) == prior_versions

      run_id = "11111111-1111-4111-8111-111111111111"

      query!(
        """
        INSERT INTO jidoka_background_runs
          (id, agent_id, idempotency_key, workflow_kind, input, state, jido_run_id,
           inserted_at, updated_at)
        VALUES
          (?, 'approval-agent', 'approval-key', 'agent_approval', '{}', 'waiting', ?,
           CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
        """,
        [run_id, run_id]
      )

      query!(
        """
        INSERT INTO jidoka_run_approvals
          (run_id, prompt, details, state, inserted_at, updated_at)
        VALUES
          (?, 'Keep this decision', '{}', 'pending', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
        """,
        [run_id]
      )

      latest_version = List.last(@migration_versions)
      assert [^latest_version] = migrate!()
      assert [["Keep this decision"]] = query!("SELECT prompt FROM jidoka_run_approvals").rows

      assert [["agent_approval"]] =
               query!("SELECT workflow_kind FROM jidoka_background_runs").rows

      assert [[background_run_sql]] =
               query!(
                 "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'jidoka_background_runs'"
               ).rows

      assert background_run_sql =~ "timer_delivery"
      assert query!("PRAGMA foreign_key_check").rows == []
    end

    test "initial schema rolls back cleanly", context do
      start_repo!(context.database)
      unload_packaged_migration()

      assert @migration_versions = migrate!()
      assert Enum.reverse(@migration_versions) == rollback!()

      assert %{rows: []} =
               query!("""
               SELECT name
               FROM sqlite_master
               WHERE type = 'table'
                 AND (name LIKE 'jidoka_%' OR name LIKE 'jido_%')
               """)
    end

    defp start_repo!(database) do
      config = [
        database: database,
        encryption: false,
        experimental: [:index_method],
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

    defp migrate_to!(version) do
      Ecto.Migrator.run(
        LifecycleRepo,
        Application.app_dir(:jidoka, "priv/repo/sqlite/migrations"),
        :up,
        to: version
      )
    end

    defp rollback! do
      Ecto.Migrator.run(
        LifecycleRepo,
        Application.app_dir(:jidoka, "priv/repo/sqlite/migrations"),
        :down,
        all: true
      )
    end

    defp query!(statement, params \\ []) do
      Ecto.Adapters.SQL.query!(LifecycleRepo, statement, params)
    end

    defp put_checkpoint(key, value) do
      case LifecycleRepo.insert_all(
             Jido.Persistence.Ecto.Record,
             [%{key: key, value: value, write_token: :crypto.strong_rand_bytes(16)}],
             on_conflict: {:replace, [:value, :write_token]},
             conflict_target: [:key]
           ) do
        {1, nil} -> :ok
      end
    end

    defp get_checkpoint(key) do
      case LifecycleRepo.get(Jido.Persistence.Ecto.Record, key) do
        nil -> {:error, :not_found}
        %{value: value} -> {:ok, value}
      end
    end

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
        Jidoka.Repo.Sqlite.Migrations.InitialSchema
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
