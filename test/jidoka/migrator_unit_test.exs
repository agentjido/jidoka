defmodule Jidoka.MigratorUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.{Migrator, Storage}
  alias Jidoka.Migrator.Host

  @moduletag :unit

  @repository Jidoka.Repo.Postgres
  @last_v12_id 20_261_129_022_500
  @last_v13_id 20_261_129_204_253
  @last_v14_id 20_261_129_205_530
  @last_v16_id 20_261_207_144_451
  @first_id 20_261_031_143_250

  setup do
    stub(Storage, :target, fn -> :server end)
    stub(Storage, :repo, fn -> @repository end)
    stub(Storage, :migration_path, fn -> "release/migrations" end)

    stub(Ecto.Migrator, :with_repo, fn @repository, operation ->
      {:ok, operation.(@repository), []}
    end)

    :ok
  end

  test "preserves public version positions for a pinned upgrade and rollback" do
    expect(Ecto.Adapters.SQL, :query!, fn @repository,
                                          "SELECT to_regclass('jidoka_agents') IS NOT NULL",
                                          [] ->
      %{rows: [[false]]}
    end)

    expect(Ecto.Migrator, :run, fn @repository, "release/migrations", :up, [to: @last_v13_id] ->
      [@last_v13_id]
    end)

    expect(Ecto.Migrator, :run, fn @repository, "release/migrations", :down, [to: @last_v12_id] ->
      [@last_v13_id, @last_v12_id]
    end)

    assert :ok = Migrator.up(version: 13)
    assert :ok = Migrator.down(version: 12)
  end

  test "maps migration IDs to package versions independently of unrelated history" do
    expect(Ecto.Migrator, :migrated_versions, fn @repository ->
      [1, @last_v12_id, @last_v14_id]
    end)

    expect(Ecto.Migrator, :migrated_versions, fn @repository -> [1, @first_id] end)
    expect(Ecto.Migrator, :migrated_versions, fn @repository -> [1] end)

    expect(Ecto.Migrator, :migrated_versions, fn @repository ->
      [@last_v16_id]
    end)

    assert Migrator.current_version() == 19
    assert Migrator.migrated_version() == 14
    assert Migrator.migrated_version() == 1
    assert Migrator.migrated_version() == 0
    assert Migrator.migrated_version() == 16
  end

  test "rejects unsupported targets and invalid versions before preparing a repository" do
    reject(Ecto.Migrator, :with_repo, 2)
    stub(Storage, :target, fn -> :desktop end)

    for version <- [0, Migrator.current_version() + 1, "12"] do
      assert_raise ArgumentError, ~r/migration version must be between/, fn ->
        Migrator.up(version: version)
      end
    end

    assert_raise Ecto.MigrationError, ~r/require the PostgreSQL target/, fn ->
      Migrator.up()
    end
  end

  test "rejects a legacy layout before migration and reports an unavailable repository" do
    reject(Ecto.Migrator, :run, 4)

    expect(Ecto.Adapters.SQL, :query!, fn @repository,
                                          "SELECT to_regclass('jidoka_agents') IS NOT NULL",
                                          [] ->
      %{rows: [[true]]}
    end)

    assert_raise Ecto.MigrationError, ~r/legacy Jidoka schema requires a separate database/, fn ->
      Migrator.up()
    end

    expect(Ecto.Migrator, :with_repo, fn @repository, _operation -> {:error, :unavailable} end)

    assert_raise Ecto.MigrationError, ~r/could not start the Jidoka repository/, fn ->
      Migrator.down()
    end
  end

  test "reads only Jidoka history for a shared host, including a fresh install" do
    stub(Storage, :shared_repo?, fn @repository -> true end)
    expect(@repository, :query!, fn "SELECT to_regclass(" <> _ -> %{rows: [[false]]} end)
    expect(@repository, :query!, fn "SELECT to_regclass(" <> _ -> %{rows: [[true]]} end)

    expect(
      @repository,
      :query!,
      fn "SELECT version FROM jidoka_schema_migrations ORDER BY version" ->
        %{rows: [[@first_id], [@last_v12_id]]}
      end
    )

    assert Migrator.migrated_version() == 0
    assert Migrator.migrated_version() == 12
    assert {:error, {:migration_failed, :use_host_migrations}} = Jidoka.Release.Migrator.run()
  end

  test "refuses to start another migrator outside the host transaction" do
    stub(Storage, :shared_repo?, fn @repository -> true end)
    expect(@repository, :in_transaction?, 2, fn -> false end)
    reject(Ecto.Migrator, :run, 4)

    assert_raise Ecto.MigrationError, ~r/transactional migration/, fn -> Migrator.up() end
    assert_raise Ecto.MigrationError, ~r/transactional migration/, fn -> Migrator.down() end
  end

  test "host upgrades and rollbacks keep the pinned version range" do
    versions = Migrator.versions()
    twelve = Enum.take(versions, 12)
    fourteen = Enum.take(versions, 14)
    assert Host.pending([], :up, 12) == twelve
    assert Host.pending(twelve, :up, 14) == [@last_v13_id, @last_v14_id]
    assert Host.pending(fourteen, :up, 12) == []
    assert Host.pending(fourteen, :down, 13) == [@last_v14_id, @last_v13_id]
    assert Host.pending(twelve, :down, 1) == Enum.reverse(twelve)
    assert Host.pending([], :down, 1) == []
  end

  test "refuses to change a host history with missing or unknown versions" do
    for applied <- [[@last_v12_id], Migrator.versions() ++ [99_999_999_999_999]] do
      assert_raise Ecto.MigrationError, ~r/incomplete or newer/, fn ->
        Host.pending(applied, :down, 1)
      end
    end
  end
end
