if Application.compile_env!(:jidoka, :storage).target == :server do
  defmodule Jidoka.Release.PostgresMigratorTest do
    use ExUnit.Case, async: false

    alias Jidoka.Release.Migrator
    alias JidokaTest.PostgresMigrationRepo, as: MigrationRepo

    @turn_versions [20_261_129_204_253, 20_261_129_205_530, 20_261_207_132_716]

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

      assert Enum.take(versions, -3) == @turn_versions
      assert :ok = Migrator.schema_check(repo: MigrationRepo)

      assert %{rows: [[0]]} =
               Ecto.Adapters.SQL.query!(
                 MigrationRepo,
                 "SELECT count(*) FROM jidoka_history_entries",
                 []
               )
    end

    test "an upgrade from version 12 preserves checkpoint data and runs only once" do
      path = Jidoka.Storage.migration_path()

      assert versions = Jidoka.Migrator.migrate_postgres(MigrationRepo, path, :up, 12)
      assert length(versions) == 12

      assert %{num_rows: 1} =
               Ecto.Adapters.SQL.query!(
                 MigrationRepo,
                 "INSERT INTO jido_persistence_records (key, value, write_token) VALUES ($1, $2, $3)",
                 [<<1>>, <<2, 3>>, <<4>>]
               )

      assert {:ok, %{pending_versions: @turn_versions, migrated_versions: @turn_versions}} =
               Migrator.run(repo: MigrationRepo)

      assert %{rows: [[<<2, 3>>]]} =
               Ecto.Adapters.SQL.query!(
                 MigrationRepo,
                 "SELECT value FROM jido_persistence_records WHERE key = $1",
                 [<<1>>]
               )

      assert {:ok, %{pending_versions: [], migrated_versions: []}} =
               Migrator.run(repo: MigrationRepo)
    end
  end
end
