defmodule Jidoka.Release.MigratorUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Ecto.Adapters.SQL
  alias Jidoka.{Release, Storage}
  alias Jidoka.Release.{Backup, Migrator, Schema}

  import ExUnit.CaptureIO

  @moduletag :unit
  @current [{:up, 1, "completed_base"}]
  @pending [{:down, 3, "third"}, {:up, 1, "completed_base"}, {:down, 2, "second"}]
  @target Application.compile_env!(:jidoka, [:storage, :target])

  test "requires a complete migration ledger before it reads tables" do
    for {migrations, reason} <- [
          {[], :missing_migrations},
          {:offline, :migrations},
          {@pending, {:pending_migrations, [2, 3]}}
        ] do
      assert {:error, {:schema_check_failed, ^reason}} =
               Migrator.check_schema(
                 migrations: fn -> migrations end,
                 query: fn _, _, _ -> flunk("the ledger must be complete first") end
               )
    end
  end

  test "distinguishes a missing schema, a legacy schema, and an unavailable check" do
    missing = fn _repo, _statement, [] -> {:error, :missing} end

    assert {:error, {:schema_check_failed, :required_tables}} =
             Migrator.check_schema(migrations: fn -> @current end, query: missing)

    for new_schema_exists? <- [false, true] do
      legacy = fn _repo, statement, [] ->
        if not new_schema_exists? and String.contains?(statement, "jidoka_agent_revision"),
          do: {:error, :missing_new_columns},
          else: {:ok, %{rows: []}}
      end

      assert {:error, {:schema_check_failed, :reset_required}} =
               Migrator.check_schema(migrations: fn -> @current end, query: legacy)
    end

    assert {:error, {:schema_check_failed, :unavailable}} =
             Migrator.check_schema(migrations: fn -> raise "private driver details" end)
  end

  test "checks a running repository and handles a repository start failure" do
    repo = Jidoka.Release.CheckOnlyRepo

    start_supervised!(%{
      id: repo,
      start: {Agent, :start_link, [fn -> :fixture end, [name: repo]]}
    })

    assert {:error, {:schema_check_failed, :missing_migrations}} =
             Migrator.schema_check(repo: repo, migrations: fn -> [] end)

    stopped = Jidoka.Release.StoppedCheckRepo
    expect(Ecto.Migrator, :with_repo, fn ^stopped, _ -> {:error, :offline} end)
    assert {:error, {:schema_check_failed, :repo_start}} = Migrator.schema_check(repo: stopped)
  end

  test "checks integrity after a successful catalog check" do
    repo = Jidoka.Release.StoppedCheckRepo

    query = fn
      ^repo, "SELECT id FROM jidoka_agents WHERE 1 = 0", [] -> {:error, :missing_legacy_table}
      ^repo, "SELECT to_regclass(" <> _, [] -> {:ok, %{rows: [[false]]}}
      ^repo, "SELECT " <> _, [] -> {:ok, %{rows: []}}
      ^repo, "PRAGMA quick_check", [] -> {:ok, %{rows: [["ok"]]}}
    end

    expect(Schema, :check, fn ^repo, ^query, @target -> :ok end)
    expect(Ecto.Migrator, :with_repo, fn ^repo, operation -> {:ok, operation.(repo), []} end)

    assert :ok = Release.check_schema(repo: repo, migrations: fn -> @current end, query: query)
  end

  if @target == :desktop do
    test "reports sorted pending versions and respects the explicit release migration runner" do
      repo = migration_repo(@pending, false)

      assert {:ok,
              %{
                target: :desktop,
                pending_versions: [2, 3],
                migrated_versions: [2, 3],
                backup: nil
              }} =
               Migrator.run(
                 migration_path: "/migration-fixture",
                 runner: fn ^repo, "/migration-fixture" -> [2, 3] end,
                 schema_check: fn -> :ok end
               )
    end

    test "stops before the migration when no backup can be made" do
      repo = migration_repo(@pending, true)

      expect(Backup, :create, fn options ->
        assert options[:repo] == repo
        assert options[:validation] == :migration_source
        assert options[:destination] == "/backup-fixture"
        assert options[:available_bytes] == 1
        {:error, :no_space}
      end)

      assert {:error, {:backup_failed, :no_space}} =
               Migrator.run(
                 backup_destination: "/backup-fixture",
                 available_bytes: 1,
                 runner: fn _, _ -> flunk("backup must complete before migration") end
               )
    end

    test "reports whether it restored the backup after a migration failure" do
      for {restored, reason} <- [
            {{:ok, %{}}, {:migration_failed_and_restored, :failure, "digest"}},
            {{:error, :restore_failure},
             {:migration_and_restore_failed, :failure, :restore_failure}}
          ] do
        repo = migration_repo(@pending, true)
        expect(Backup, :create, fn _ -> {:ok, %{path: "/backup-fixture", sha256: "digest"}} end)

        expect(Backup, :restore, fn "/backup-fixture", options ->
          assert options[:repo] == repo
          assert options[:database] == "/db-fixture"
          assert options[:data_root] == "/root-fixture"
          assert options[:validation] == :migration_source
          restored
        end)

        assert {:error, ^reason} =
                 Migrator.run(
                   database: "/db-fixture",
                   root: "/root-fixture",
                   runner: fn ^repo, _ -> {:error, :failure} end,
                   schema_check: fn ->
                     flunk("a failed migration cannot enter the schema check")
                   end
                 )
      end
    end

    test "handles a malformed migration result and raises a redacted release error" do
      migration_repo(@current, false)

      assert {:error, {:invalid_migration_result, :unexpected}} =
               Migrator.run(runner: fn _, _ -> :unexpected end)

      expect(Ecto.Migrator, :with_repo, fn _, _ -> {:error, "private driver details"} end)
      error = assert_raise Migrator.Error, "Jidoka migration failed", &Migrator.run!/0
      assert error.reason == {:migration_failed, :repo_start}
    end

    test "prints the package migration and schema results through the default runner" do
      repo = migration_repo(@current, false)
      path = Storage.migration_path()
      expect(Ecto.Migrator, :run, fn ^repo, ^path, :up, [all: true] -> [] end)

      stub(Ecto.Migrator, :migrations, fn ^repo, ^path, [skip_table_creation: true] ->
        @current
      end)

      stub(SQL, :query, fn
        ^repo, "SELECT id FROM jidoka_agents WHERE 1 = 0", [] -> {:error, :missing_legacy_table}
        ^repo, "SELECT " <> _, [] -> {:ok, %{rows: []}}
        ^repo, "PRAGMA quick_check", [] -> {:ok, %{rows: [["ok"]]}}
      end)

      stub(Schema, :check, fn ^repo, _query, :desktop -> :ok end)

      assert capture_io(fn -> assert :ok = Release.migrate() end) |> Jason.decode!() ==
               %{
                 "status" => "current",
                 "result" => %{
                   "backup" => nil,
                   "target" => "desktop",
                   "pending_versions" => [],
                   "migrated_versions" => []
                 }
               }

      unless Process.whereis(repo) do
        expect(Ecto.Migrator, :with_repo, fn ^repo, operation -> {:ok, operation.(repo), []} end)
      end

      assert capture_io(fn -> assert :ok = Release.schema_check() end) |> Jason.decode!() ==
               %{"status" => "current", "target" => "desktop"}

      stub(SQL, :query, fn
        ^repo, "SELECT id FROM jidoka_agents WHERE 1 = 0", [] -> {:error, :missing_legacy_table}
        ^repo, "SELECT " <> _, [] -> {:ok, %{rows: []}}
        ^repo, "PRAGMA quick_check", [] -> {:ok, %{rows: [["integrity check failed"]]}}
      end)

      unless Process.whereis(repo) do
        expect(Ecto.Migrator, :with_repo, fn ^repo, operation -> {:ok, operation.(repo), []} end)
      end

      assert_raise RuntimeError, ~r/schema is not current.*integrity/, &Release.schema_check/0
    end

    defp migration_repo(ledger, existing?) do
      repo = Storage.repo()

      expect(Ecto.Migrator, :with_repo, fn ^repo, callback -> {:ok, callback.(repo), []} end)
      expect(Ecto.Migrator, :migrations, fn ^repo, _path -> ledger end)

      expect(SQL, :query, fn ^repo, "SELECT id FROM jidoka_agents WHERE 1 = 0", [] ->
        {:error, :missing_legacy_table}
      end)

      if ledger == @pending do
        count = if existing?, do: 1, else: 0

        expect(SQL, :query, fn ^repo, "SELECT count(*) FROM sqlite_master" <> _, [] ->
          {:ok, %{rows: [[count]]}}
        end)
      end

      repo
    end
  end
end
