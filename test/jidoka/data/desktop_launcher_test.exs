defmodule Jidoka.Data.DesktopLauncherTest do
  use ExUnit.Case, async: false

  @launcher Path.expand("../../../rel/overlays/bin/desktop", __DIR__)

  setup do
    root = Path.join(System.tmp_dir!(), "jidoka-launcher-#{System.unique_integer([:positive])}")
    release_root = Path.join(root, "release")
    data_root = Path.join(root, "data")
    command_log = Path.join(root, "commands.log")

    File.mkdir_p!(Path.join(release_root, "bin"))
    File.mkdir_p!(Path.join(data_root, "state"))

    release_command = Path.join([release_root, "bin", "jidoka_desktop"])

    File.write!(release_command, """
    #!/bin/sh
    set -eu

    lock_dir="$JIDO_HOME/state/.jidoka-desktop.lock"
    test -f "$lock_dir/owner"
    printf '%s|%s\n' "$JIDOKA_DESKTOP_LOCK_MODE" "$1" >> "$JIDOKA_TEST_COMMAND_LOG"

    if [ "$1" = "start" ]; then
      rm "$lock_dir/owner"
      rmdir "$lock_dir"
    fi
    """)

    File.chmod!(release_command, 0o755)
    on_exit(fn -> File.rm_rf(root) end)

    {:ok, root: root, release_root: release_root, data_root: data_root, command_log: command_log}
  end

  test "recovers a stale launcher owner before migration", context do
    write_owner(context.data_root, "999999999", "stale")

    assert {"", 0} = run_launcher(context)
    assert File.read!(context.command_log) == "borrow|eval\nadopt|start\n"
    refute File.exists?(lock_dir(context.data_root))
  end

  test "rejects a live launcher owner", context do
    write_owner(context.data_root, System.pid(), "live")

    assert {output, 1} = run_launcher(context)
    assert output =~ "data root is already locked"
    refute File.exists?(context.command_log)
    assert File.exists?(Path.join(lock_dir(context.data_root), "owner"))
  end

  test "rejects a malformed launcher owner", context do
    lock_dir = lock_dir(context.data_root)
    File.mkdir_p!(lock_dir)
    File.write!(Path.join(lock_dir, "owner"), "pid=not-a-pid\ntoken=broken\n")

    assert {output, 1} = run_launcher(context)
    assert output =~ "data root is already locked"
    refute File.exists?(context.command_log)
    assert File.read!(Path.join(lock_dir, "owner")) == "pid=not-a-pid\ntoken=broken\n"
  end

  test "rejects a lock without an owner record", context do
    File.mkdir_p!(lock_dir(context.data_root))

    assert {output, 1} = run_launcher(context)
    assert output =~ "data root is already locked"
    refute File.exists?(context.command_log)
  end

  defp run_launcher(context) do
    System.cmd("sh", [@launcher],
      env: [
        {"JIDO_HOME", context.data_root},
        {"RELEASE_ROOT", context.release_root},
        {"JIDOKA_TEST_COMMAND_LOG", context.command_log}
      ],
      stderr_to_stdout: true
    )
  end

  defp write_owner(data_root, pid, token) do
    lock_dir = lock_dir(data_root)
    File.mkdir_p!(lock_dir)

    File.write!(
      Path.join(lock_dir, "owner"),
      "pid=#{pid}\ntoken=#{token}\nacquired_at=2000-01-01T00:00:00Z\n"
    )
  end

  defp lock_dir(data_root), do: Path.join([data_root, "state", ".jidoka-desktop.lock"])
end
