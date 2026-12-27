defmodule Pickle.MigrationTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Jidoka.{Migrator, Storage}
  alias Pickle.Repo

  @upgrade 20_261_227_171_455
  @install 20_261_227_171_454

  setup do
    # Migrations need separate connections. Only use this fixture's test database.
    assert "jidoka_pickle_test" <> _ = Repo.config()[:database]

    for repo <- Enum.uniq([Repo, Storage.repo()]) do
      :ok = Sandbox.mode(repo, :auto)
      on_exit(fn -> Sandbox.mode(repo, :manual) end)
    end

    :ok
  end

  test "the host can roll back, retry and uninstall without losing host data" do
    [[id]] = Repo.query!("INSERT INTO notes DEFAULT VALUES RETURNING id").rows
    assert [@upgrade] = Ecto.Migrator.run(Repo, :down, step: 1)
    assert Migrator.migrated_version() == 18
    assert [[nil]] = Storage.repo().query!("SELECT to_regclass('jidoka_runtime_work')").rows

    if Storage.repo() == Repo do
      assert_raise RuntimeError, "host rejected the upgrade", fn ->
        Ecto.Migrator.up(Repo, @upgrade, Pickle.FailedUpgrade)
      end

      assert Migrator.migrated_version() == 18
      assert [[nil]] = Repo.query!("SELECT to_regclass('jidoka_runtime_work')").rows
    end

    assert [@upgrade] = Ecto.Migrator.run(Repo, :up, all: true)
    assert [] = Ecto.Migrator.run(Repo, :up, all: true)
    assert [@upgrade, @install] = Ecto.Migrator.run(Repo, :down, step: 2)
    assert Migrator.migrated_version() == 0
    assert [[nil]] = Storage.repo().query!("SELECT to_regclass('jidoka_users')").rows
    assert [[^id]] = Repo.query!("DELETE FROM notes WHERE id = $1 RETURNING id", [id]).rows
    assert [@install, @upgrade] = Ecto.Migrator.run(Repo, :up, all: true)
    assert :ok = Jidoka.Release.check_schema()
  end
end
