defmodule Jidoka.Data.SchemaCheckTest do
  use Jidoka.DataCase, async: false

  alias Jidoka.Data.SchemaCheck

  test "the selected migrated schema passes the startup check" do
    assert :ok = SchemaCheck.run()
  end

  test "pending migrations and missing tables stop startup" do
    assert {:error, {:schema_check_failed, {:pending_migrations, [2]}}} =
             SchemaCheck.run(migrations: fn -> [{:up, 1, "first"}, {:down, 2, "second"}] end)

    assert {:error, {:schema_check_failed, :required_tables}} =
             SchemaCheck.run(
               migrations: fn -> [{:up, 1, "first"}] end,
               query: fn _repo, _statement, _params -> {:error, :missing} end
             )
  end
end
