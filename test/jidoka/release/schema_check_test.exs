defmodule Jidoka.Release.SchemaCheckTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Release.Migrator

  test "the selected migrated schema passes the startup check" do
    assert :ok = Migrator.schema_check()
  end

  test "pending migrations and missing tables stop startup" do
    assert {:error, {:schema_check_failed, {:pending_migrations, [2]}}} =
             Migrator.check_schema(
               migrations: fn -> [{:up, 1, "first"}, {:down, 2, "second"}] end
             )

    assert {:error, {:schema_check_failed, :required_tables}} =
             Migrator.check_schema(
               migrations: fn -> [{:up, 1, "first"}] end,
               query: fn _repo, _statement, _params -> {:error, :missing} end
             )
  end

  test "a completed old Actor schema requires a database reset" do
    query = fn _repo, statement, [] ->
      cond do
        String.contains?(statement, "stream_version") -> {:error, :missing_new_columns}
        String.contains?(statement, "SELECT id, version") -> {:ok, %{rows: []}}
        true -> {:ok, %{rows: []}}
      end
    end

    assert {:error, {:schema_check_failed, :reset_required}} =
             Migrator.check_schema(
               migrations: fn -> [{:up, 1, "completed_base"}] end,
               query: query
             )
  end
end
