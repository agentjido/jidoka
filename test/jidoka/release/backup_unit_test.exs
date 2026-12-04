defmodule Jidoka.Release.BackupUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Ecto.Adapters.SQL
  alias Exqlite.Sqlite3
  alias Jidoka.Release.Backup

  @moduletag :unit
  @moduletag :tmp_dir
  @repo JidokaTest.BackupFixtureRepo

  setup %{tmp_dir: root} do
    state = Path.join(root, "state")
    File.mkdir!(state)

    %{
      source: Path.join(root, "source.sqlite3"),
      database: Path.join(state, "jidoka.sqlite3"),
      opts: [repo: @repo, data_root: root, validation: :migration_source]
    }
  end

  test "rejects missing sources and any restore with the selected repository running", ctx do
    assert {:error, :database_missing} = Backup.create(database: ctx.database)
    assert {:error, :backup_missing} = Backup.validate(ctx.source, repo: @repo)
    assert {:error, :backup_missing} = Backup.restore(ctx.source, restore_options(ctx))

    start_supervised!(%{id: @repo, start: {Agent, :start_link, [fn -> nil end, [name: @repo]]}})
    assert {:error, :repo_running} = Backup.restore(ctx.source, restore_options(ctx))
  end

  test "checks source integrity and disk space before it takes a snapshot", ctx do
    File.write!(ctx.database, "original")
    options = restore_options(ctx) ++ [destination: ctx.source, available_bytes: 1]

    expect(SQL, :query, fn @repo, "PRAGMA quick_check", [] ->
      {:ok, %{rows: [["damaged"]]}}
    end)

    assert {:error, :source_integrity} = Backup.create(options)

    expect(SQL, :query, fn @repo, "PRAGMA quick_check", [] ->
      {:ok, %{rows: [["ok"]]}}
    end)

    assert {:error, {:insufficient_space, 1_048_576}} = Backup.create(options)
    refute File.exists?(ctx.source)
  end

  test "moves the prior database and its sidecar into quarantine on successful restore", ctx do
    write_database_pair(ctx)
    mock_readonly_catalog()

    assert {:ok, %{database: database, quarantine: quarantine, source_sha256: digest}} =
             Backup.restore(ctx.source, restore_options(ctx))

    assert database == ctx.database
    assert File.read!(database) == "backup"
    assert File.read!(Path.join(quarantine, "jidoka.sqlite3")) == "original"
    assert File.read!(Path.join(quarantine, "jidoka.sqlite3-wal")) == "original WAL"
    assert digest == Backup.manifest(ctx.source).sha256
    assert digest == :sha256 |> :crypto.hash("backup") |> Base.encode16(case: :lower)
    refute File.exists?(database <> "-wal")
  end

  test "restores the prior data if the installed file fails validation", ctx do
    write_database_pair(ctx)
    mock_readonly_catalog(ctx.database)

    assert {:error, :invalid_backup} = Backup.restore(ctx.source, restore_options(ctx))

    assert File.read!(ctx.database) == "original"
    assert File.read!(ctx.database <> "-wal") == "original WAL"
    assert File.read!(ctx.source) == "backup"

    assert Enum.sort(File.ls!(Path.dirname(ctx.database))) == [
             "jidoka.sqlite3",
             "jidoka.sqlite3-wal"
           ]
  end

  defp restore_options(ctx), do: [database: ctx.database] ++ ctx.opts

  defp write_database_pair(ctx) do
    File.write!(ctx.source, "backup")
    File.write!(ctx.database, "original")
    File.write!(ctx.database <> "-wal", "original WAL")
  end

  defp mock_readonly_catalog(invalid_path \\ nil) do
    stub(Sqlite3, :open, fn path, [mode: :readonly] ->
      assert File.regular?(path)
      if path == invalid_path, do: {:error, :corrupted}, else: {:ok, path}
    end)

    stub(Sqlite3, :prepare, fn _connection, sql -> {:ok, {sql, make_ref()}} end)

    stub(Sqlite3, :step, fn _connection, {sql, id} ->
      case Process.get(id, catalog_rows(sql)) do
        [] ->
          :done

        [row | remaining] ->
          Process.put(id, remaining)
          {:row, row}
      end
    end)

    stub(Sqlite3, :release, fn _connection, {_sql, id} ->
      Process.delete(id)
      :ok
    end)

    stub(Sqlite3, :close, fn _connection -> :ok end)
  end

  defp catalog_rows("PRAGMA integrity_check"), do: [["ok"]]
  defp catalog_rows("SELECT version FROM schema_migrations" <> _), do: [[1]]

  defp catalog_rows("SELECT name, sql FROM sqlite_master" <> _) do
    for table <- ~w(jidoka_users jidoka_settings), do: [table, "CREATE TABLE " <> table]
  end

  defp catalog_rows(_sql), do: []
end
