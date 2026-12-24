if Application.compile_env!(:jidoka, :storage).target == :server do
  defmodule Jidoka.Release.PostgresMigratorTest do
    use ExUnit.Case, async: false

    alias Ecto.Adapters.SQL
    alias Jidoka.Release.Migrator
    alias JidokaTest.PostgresMigrationRepo, as: MigrationRepo

    @turn_versions [
      20_261_129_204_253,
      20_261_129_205_530,
      20_261_207_132_716,
      20_261_207_144_451,
      20_261_213_005_757,
      20_261_213_022_809,
      20_261_223_224_014
    ]

    setup do
      database = "jidoka_release_test_#{System.pid()}_#{System.unique_integer([:positive])}"

      options =
        :jidoka
        |> Application.fetch_env!(Jidoka.Repo.Postgres)
        |> Keyword.merge(database: database, pool: DBConnection.ConnectionPool, pool_size: 2)

      assert :ok = Ecto.Adapters.Postgres.storage_up(options)
      on_exit(fn -> assert :ok = Ecto.Adapters.Postgres.storage_down(options) end)
      start_supervised!({MigrationRepo, options})
      :ok
    end

    test "the release runner migrates a new database including the Turn history table" do
      assert {:ok, %{target: :server, migrated_versions: versions, backup: nil}} =
               Migrator.run(repo: MigrationRepo)

      assert Enum.take(versions, -7) == @turn_versions
      assert :ok = Migrator.schema_check(repo: MigrationRepo)

      assert %{rows: [[0]]} =
               SQL.query!(
                 MigrationRepo,
                 "SELECT count(*) FROM jidoka_history_entries",
                 []
               )
    end

    test "upgrading a history database adds the recent room index and preserves history" do
      path = Jidoka.Storage.migration_path()
      assert length(Jidoka.Migrator.migrate_postgres(MigrationRepo, path, :up, 15)) == 15

      sql = """
      INSERT INTO jidoka_history_entries
        (entry_id, room_id, agent_id, session_id, turn_id, sequence, at, kind, body)
      VALUES ('entry', 'room', 'agent', 'session', 'turn', 1, 2, 'tool_result', 'saved result')
      """

      assert %{num_rows: 1} = SQL.query!(MigrationRepo, sql, [])

      assert {:ok,
              %{
                migrated_versions: [
                  20_261_207_144_451,
                  20_261_213_005_757,
                  20_261_213_022_809,
                  20_261_223_224_014
                ]
              }} =
               Migrator.run(repo: MigrationRepo)

      assert %{rows: indexes} =
               SQL.query!(
                 MigrationRepo,
                 """
                 SELECT indexdef FROM pg_indexes
                 WHERE tablename = 'jidoka_history_entries'
                 ORDER BY indexname
                 """,
                 []
               )

      definitions = List.flatten(indexes)

      assert Enum.any?(
               definitions,
               &String.ends_with?(&1, "(room_id, agent_id, at DESC, entry_id)")
             )

      assert Enum.any?(definitions, &String.ends_with?(&1, "(room_id, at DESC, entry_id)"))
      refute Enum.any?(definitions, &String.ends_with?(&1, "(room_id, agent_id)"))

      assert %{rows: [["saved result"]]} =
               SQL.query!(
                 MigrationRepo,
                 "SELECT body FROM jidoka_history_entries",
                 []
               )
    end

    test "the account migration preserves existing direct revisions through upgrade and rollback" do
      path = Jidoka.Storage.migration_path()
      assert length(Jidoka.Migrator.migrate_postgres(MigrationRepo, path, :up, 17)) == 17

      SQL.query!(
        MigrationRepo,
        """
        INSERT INTO jidoka_agent_revision (agent_id, version, document, inserted_at)
        VALUES ('saved', 1, '{"name":"Saved"}', NOW())
        """,
        []
      )

      assert {:ok, %{migrated_versions: [20_261_213_022_809, 20_261_223_224_014]}} =
               Migrator.run(repo: MigrationRepo)

      assert %{rows: [["saved", "Saved", nil]]} =
               SQL.query!(
                 MigrationRepo,
                 "SELECT agent_id, document->>'name', inference_connection_id FROM jidoka_agent_revision",
                 []
               )

      assert [20_261_223_224_014, 20_261_213_022_809] =
               Jidoka.Migrator.migrate_postgres(MigrationRepo, path, :down, 18)

      assert %{rows: [["saved", "Saved"]]} =
               SQL.query!(
                 MigrationRepo,
                 "SELECT agent_id, document->>'name' FROM jidoka_agent_revision",
                 []
               )
    end

    test "an upgrade from version 12 preserves checkpoint data and runs only once" do
      path = Jidoka.Storage.migration_path()

      assert versions = Jidoka.Migrator.migrate_postgres(MigrationRepo, path, :up, 12)
      assert length(versions) == 12

      assert %{num_rows: 1} =
               SQL.query!(
                 MigrationRepo,
                 "INSERT INTO jido_persistence_records (key, value, write_token) VALUES ($1, $2, $3)",
                 [<<1>>, <<2, 3>>, <<4>>]
               )

      assert {:ok, %{pending_versions: @turn_versions, migrated_versions: @turn_versions}} =
               Migrator.run(repo: MigrationRepo)

      assert %{rows: [[<<2, 3>>]]} =
               SQL.query!(
                 MigrationRepo,
                 "SELECT value FROM jido_persistence_records WHERE key = $1",
                 [<<1>>]
               )

      assert {:ok, %{pending_versions: [], migrated_versions: []}} =
               Migrator.run(repo: MigrationRepo)
    end
  end
end
