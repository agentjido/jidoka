defmodule Jidoka.Release.CommandsTest do
  use Jidoka.StorageCase, async: false

  import ExUnit.CaptureIO

  alias Jidoka.Release

  test "release migration and schema commands print JSON results" do
    migration = capture_io(fn -> assert :ok = Release.migrate() end) |> Jason.decode!()
    assert migration["status"] == "current"
    assert migration["result"]["pending_versions"] == []

    schema = capture_io(fn -> assert :ok = Release.schema_check() end) |> Jason.decode!()
    assert schema == %{"status" => "current", "target" => "desktop"}
  end

  test "release audit prints a redacted JSON manifest" do
    audit = capture_io(fn -> assert :ok = Release.audit() end) |> Jason.decode!()
    assert audit["compiled_target"] == "desktop"
    assert is_integer(audit["actor_count"])
    assert is_binary(audit["schema_fingerprint"])
  end

  test "release backup creates a validated file in the test data root" do
    output = capture_io(fn -> assert :ok = Release.backup() end)
    manifest = Jason.decode!(output)

    on_exit(fn -> File.rm(manifest["path"]) end)

    assert manifest["target"] == "desktop"
    assert File.regular?(manifest["path"])
    assert :ok = Jidoka.Release.Backup.validate(manifest["path"])
  end

  test "release restore reports the stopped-application requirement" do
    assert_raise RuntimeError, ~r/application_running/, fn ->
      Release.restore("not-read")
    end
  end
end
