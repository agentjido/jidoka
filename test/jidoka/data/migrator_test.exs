defmodule Jidoka.Data.MigratorTest do
  use Jidoka.DataCase, async: false

  alias Jidoka.Data.Migrator

  test "release migration is idempotent for the selected target" do
    assert {:ok,
            %{
              target: target,
              pending_versions: [],
              migrated_versions: [],
              backup: nil
            }} = Migrator.run(lock?: false)

    assert target == Jidoka.Data.target()
    assert :ok = Migrator.schema_check()
  end
end
