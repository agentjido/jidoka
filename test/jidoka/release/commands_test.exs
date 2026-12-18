defmodule Jidoka.Release.CommandsTest do
  use Jidoka.StorageCase, async: false

  import ExUnit.CaptureIO

  alias Jidoka.Release
  alias Jidoka.Release.Backup

  @target Application.compile_env!(:jidoka, [:storage, :target])

  test "release migration and schema commands print JSON results" do
    migration = capture_io(fn -> assert :ok = Release.migrate() end) |> Jason.decode!()
    assert migration["status"] == "current"
    assert migration["result"]["pending_versions"] == []

    schema = capture_io(fn -> assert :ok = Release.schema_check() end) |> Jason.decode!()
    assert schema == %{"status" => "current", "target" => Atom.to_string(@target)}
  end

  test "release audit prints a redacted JSON manifest" do
    audit = capture_io(fn -> assert :ok = Release.audit() end) |> Jason.decode!()
    assert audit["compiled_target"] == Atom.to_string(@target)
    assert is_integer(audit["agent_count"])
    assert is_binary(audit["schema_fingerprint"])
  end

  if @target == :desktop do
    test "release backup creates a validated file in the test data root" do
      output = capture_io(fn -> assert :ok = Release.backup() end)
      manifest = Jason.decode!(output)

      on_exit(fn -> File.rm(manifest["path"]) end)

      assert manifest["target"] == "desktop"
      assert File.regular?(manifest["path"])
      assert :ok = Backup.validate(manifest["path"])
    end

    test "release restore reports the stopped-application requirement" do
      assert_raise RuntimeError, ~r/application_running/, fn ->
        Release.restore("not-read")
      end
    end
  else
    test "Server rejects Desktop backup and restore commands" do
      assert_raise RuntimeError, ~r/requires the Desktop artifact/, fn -> Release.backup() end

      assert_raise RuntimeError, ~r/requires the Desktop artifact/, fn ->
        Release.restore("unused")
      end
    end
  end
end
