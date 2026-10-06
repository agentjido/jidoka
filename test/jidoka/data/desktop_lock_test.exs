defmodule Jidoka.Data.DesktopLockTest do
  use ExUnit.Case, async: false

  alias Jidoka.Data.DesktopLock

  setup do
    root = Path.join(System.tmp_dir!(), "jidoka-lock-#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf(root) end)
    {:ok, root: root}
  end

  test "one owner holds the canonical data root until release", %{root: root} do
    assert {:ok, first} = DesktopLock.acquire(root: root, token: "first")
    assert {:error, :desktop_data_root_locked} = DesktopLock.acquire(root: root, token: "second")

    assert :ok = DesktopLock.release(first)
    assert {:ok, second} = DesktopLock.acquire(root: root, token: "second")
    assert :ok = DesktopLock.release(second)
  end

  test "a dead owner record can be recovered", %{root: root} do
    lock_path = Path.join([root, "state", ".jidoka-desktop.lock"])
    File.mkdir_p!(lock_path)

    File.write!(
      Path.join(lock_path, "owner"),
      "pid=999999999\ntoken=stale\nacquired_at=2000-01-01T00:00:00Z\n"
    )

    assert {:ok, handle} = DesktopLock.acquire(root: root, token: "replacement")
    assert handle.owner?
    assert :ok = DesktopLock.release(handle)
  end

  test "a launcher token can be borrowed and then adopted", %{root: root} do
    assert {:ok, launcher} = DesktopLock.acquire(root: root, token: "launcher")

    assert {:ok, borrowed} =
             DesktopLock.acquire(root: root, token: "launcher", mode: "borrow")

    refute borrowed.owner?
    assert :ok = DesktopLock.release(borrowed)
    assert File.dir?(launcher.path)

    assert {:ok, adopted} =
             DesktopLock.acquire(root: root, token: "launcher", mode: "adopt")

    assert adopted.owner?
    assert :ok = DesktopLock.release(adopted)
    refute File.exists?(launcher.path)
  end
end
