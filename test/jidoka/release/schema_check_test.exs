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
end
