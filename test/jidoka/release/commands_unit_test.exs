defmodule Jidoka.Release.CommandsUnitTest do
  use ExUnit.Case, async: false
  use Mimic

  import ExUnit.CaptureIO

  alias Jidoka.{Release, Storage}
  alias Jidoka.Release.Backup

  @moduletag :unit

  test "raises a distinct error when the release repository cannot start" do
    repo = Storage.repo()
    stub(Ecto.Migrator, :with_repo, fn ^repo, _operation -> {:error, :unavailable} end)

    assert_raise RuntimeError, "Jidoka audit failed: repo_start", fn -> Release.audit() end

    assert_raise Release.Migrator.Error, "Jidoka migration failed", fn -> Release.migrate() end
  end

  test "prints the backup manifest and reports validation errors on Desktop" do
    if Storage.target() == :desktop do
      repo = Storage.repo()
      manifest = %{target: "desktop", path: "backup.sqlite3"}

      expect(Ecto.Migrator, :with_repo, fn ^repo, operation -> {:ok, operation.(repo), []} end)
      expect(Backup, :create, fn [repo: ^repo] -> {:ok, manifest} end)
      expect(Backup, :restore, fn "backup.sqlite3" -> {:error, :integrity_check_failed} end)
      expect(Backup, :restore, fn "backup.sqlite3" -> {:ok, manifest} end)

      assert capture_io(fn -> assert :ok = Release.backup() end) |> Jason.decode!() ==
               %{"target" => "desktop", "path" => "backup.sqlite3"}

      assert_raise RuntimeError, "Jidoka restore failed: :integrity_check_failed", fn ->
        Release.restore("backup.sqlite3")
      end

      assert capture_io(fn -> assert :ok = Release.restore("backup.sqlite3") end)
             |> Jason.decode!() == %{"target" => "desktop", "path" => "backup.sqlite3"}
    else
      assert_raise RuntimeError, ~r/requires the Desktop artifact/, fn -> Release.backup() end

      assert_raise RuntimeError, ~r/requires the Desktop artifact/, fn ->
        Release.restore("backup.sqlite3")
      end
    end
  end
end
