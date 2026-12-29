defmodule Jidoka.Storage.SqliteLifecycleTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL

  if Application.compile_env!(:jidoka, :storage).target == :desktop do
    alias Jidoka.Release.Backup
    alias JidokaTest.SqliteLifecycleRepo, as: LifecycleRepo

    alias JidokaTest.StoredDefinitionRevision, as: Revision

    @migration_versions [
      20_261_031_143_257,
      20_261_123_200_000,
      20_261_124_014_753,
      20_261_124_135_457,
      20_261_124_140_814,
      20_261_124_141_307,
      20_261_124_141_308,
      20_261_124_211_630,
      20_261_124_212_356,
      20_261_125_154_626,
      20_261_128_180_000,
      20_261_129_022_500,
      20_261_129_204_253,
      20_261_129_205_531,
      20_261_207_132_703,
      20_261_213_005_754,
      20_261_213_022_752,
      20_261_223_224_016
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

    test "the account migration preserves the direct model on an existing revision", context do
      start_repo!(context.database)
      unload_packaged_migration()
      migrate!(to: 20_261_213_005_754)

      query!("""
      INSERT INTO jidoka_agent_revision (agent_id, version, document, inserted_at)
      VALUES ('saved', 1, '{"name":"Saved"}', '2026-12-12 12:00:00.000000')
      """)

      assert [20_261_213_022_752, 20_261_223_224_016] = migrate!()

      assert %{rows: [["saved", "Saved", nil]]} =
               query!(
                 "SELECT agent_id, json_extract(document, '$.name'), inference_connection_id FROM jidoka_agent_revision"
               )
    end

    test "fresh install, restart, backup, restore, and checkpoint recovery", context do
      start_repo!(context.database)
      unload_packaged_migration()

      assert @migration_versions = migrate!()

      assert [] = migrate!()
      assert retired_runtime_tables() == []

      insert_revision("first", "First")
      insert_revision("second", "Second")
      checkpoint_key = <<0, 10, 0, 11>>
      first_checkpoint = <<255, 0, 1, 0>>
      assert :ok = put_checkpoint(checkpoint_key, first_checkpoint)

      stop_repo()
      start_repo!(context.database)

      assert LifecycleRepo.aggregate(Revision, :count) == 2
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

      insert_revision("after-backup", "After Backup")

      stop_repo()

      File.write!(context.database <> "-wal", "stale wal")
      File.write!(context.database <> "-shm", "stale shm")
      history_files = Jidoka.Storage.turn_history_files(context.database)
      Enum.each(history_files, &File.write!(&1, "stale turn history"))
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

      for path <- history_files do
        refute File.exists?(path)
        assert File.exists?(Path.join(restore.quarantine, Path.basename(path)))
      end

      start_repo!(context.database)

      assert LifecycleRepo.aggregate(Revision, :count) == 2
      refute LifecycleRepo.get_by(Revision, agent_id: "after-backup", version: 1)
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

      insert_revision(agent_id, "Live WAL Agent")

      assert :ok = put_checkpoint(checkpoint_key, checkpoint_value)
      assert Process.whereis(LifecycleRepo)

      assert {:ok, _manifest} =
               Backup.create(
                 repo: LifecycleRepo,
                 database: context.database,
                 destination: context.backup
               )

      assert "Live WAL Agent" ==
               sqlite_scalar(
                 context.backup,
                 "SELECT json_extract(document, '$.name') FROM jidoka_agent_revision WHERE agent_id = ?",
                 [
                   agent_id
                 ]
               )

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
               SQL.query(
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

    test "chat history migration projects existing reply chains", context do
      start_repo!(context.database)
      unload_packaged_migration()

      previous = Enum.take(@migration_versions, 3)
      history_migration = Enum.at(@migration_versions, 3)
      assert ^previous = migrate!(to: List.last(previous))

      for room_id <- ["room", "other"] do
        query!(
          """
          INSERT INTO jidoka_chat_rooms (id, owner_user_id, inserted_at, updated_at)
          VALUES (?, 'owner', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
          """,
          [room_id]
        )
      end

      for {id, room_id, sequence, actor, links} <- [
            {"root", "room", 1, "human", %{}},
            {"reply", "room", 2, "agent", %{"thread_id" => "root"}},
            {"nested", "room", 3, "human", %{"reply_to_id" => "reply"}},
            {"wrong-root", "room", 4, "human",
             %{"thread_id" => "wrong-root", "reply_to_id" => "reply"}},
            {"other-root", "other", 1, "human", %{}},
            {"other-reply", "other", 2, "agent", %{"reply_to_id" => "root"}}
          ] do
        payload = Map.put(links, "actor", %{"kind" => actor, "id" => "same-id"})

        query!(
          """
          INSERT INTO jidoka_chat_messages
            (id, room_id, sequence, payload, occurred_at_ms, inserted_at)
          VALUES (?, ?, ?, ?, 0, CURRENT_TIMESTAMP)
          """,
          [id, room_id, sequence, Jason.encode!(payload)]
        )
      end

      assert migrate!(to: history_migration) == [history_migration]

      assert query!("""
             SELECT id, thread_id, reply_to_id, reply_author_key,
                    thread_activity_sequence, thread_reply_count, payload ->> 'thread_id'
             FROM jidoka_chat_messages
             ORDER BY room_id DESC, sequence
             """).rows == [
               ["root", nil, nil, nil, 3, 2, nil],
               ["reply", "root", "root", "human:same-id", nil, 0, "root"],
               ["nested", "root", "reply", "agent:same-id", nil, 0, nil],
               ["wrong-root", nil, nil, nil, nil, 0, "wrong-root"],
               ["other-root", nil, nil, nil, nil, 0, nil],
               ["other-reply", nil, nil, nil, nil, 0, nil]
             ]
    end

    test "Realm Profile migration preserves existing Realm definitions", context do
      start_repo!(context.database)
      unload_packaged_migration()

      profile_migration = 20_261_124_212_356
      previous = Enum.take_while(@migration_versions, &(&1 < profile_migration))
      assert ^previous = migrate!(to: List.last(previous))

      config = Jason.encode!(%{"provider" => "local", "access" => "read_only"})
      timestamp = "2026-11-24 20:00:00"

      query!(
        """
        INSERT INTO jidoka_realms (id, config, archived, inserted_at, updated_at)
        VALUES ('existing-realm', ?, 1, ?, ?)
        """,
        [config, timestamp, timestamp]
      )

      assert [^profile_migration] = migrate!(to: profile_migration)

      assert [["existing-realm", "local-files", ^config, 1, ^timestamp, ^timestamp]] =
               query!(
                 "SELECT id, profile_id, config, archived, inserted_at, updated_at FROM jidoka_realms"
               ).rows

      assert [["Local files", "local", "read_write"]] =
               query!("SELECT name, provider, config ->> 'access' FROM jidoka_realm_profiles").rows

      assert [[_, _, "jidoka_realm_profiles", "profile_id", "id" | _]] =
               query!("PRAGMA foreign_key_list('jidoka_realms')").rows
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

    defp retired_runtime_tables do
      query!("""
      SELECT name FROM sqlite_master
      WHERE type = 'table'
        AND (
          name GLOB 'jidoka_ingress_*'
          OR name IN ('jidoka_background_runs', 'jidoka_run_approvals',
                      'jidoka_messages', 'jidoka_session_requests', 'jidoka_sessions')
        )
      """).rows
    end

    defp insert_revision(id, name) do
      LifecycleRepo.insert!(%Revision{
        agent_id: id,
        version: 1,
        document: JidokaTest.DefinitionFixtures.document(id, name),
        inserted_at: DateTime.utc_now()
      })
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

    defp migrate!(opts \\ [all: true]), do: run_migrations(:up, opts)

    defp rollback!, do: run_migrations(:down, all: true)

    # Ecto compiles each migration file again. Keep its redefinition warnings
    # out of the test output.
    defp run_migrations(direction, opts) do
      {versions, _diagnostics} =
        Code.with_diagnostics(fn ->
          Ecto.Migrator.run(
            LifecycleRepo,
            Application.app_dir(:jidoka, "priv/repo/sqlite/migrations"),
            direction,
            opts
          )
        end)

      versions
    end

    defp query!(statement, params \\ []) do
      SQL.query!(LifecycleRepo, statement, params)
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
        Jidoka.Repo.Sqlite.Migrations.InitialSchema,
        Jidoka.Repo.Sqlite.Migrations.AddChatThreadHistory,
        Jidoka.Repo.Sqlite.Migrations.AddManagedChatRooms,
        Jidoka.Repo.Sqlite.Migrations.AddChatSearchAndSummaries,
        Jidoka.Repo.Sqlite.Migrations.AddChatReplyWork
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
