defmodule Jidoka.Release.DataLockTest do
  use ExUnit.Case, async: false

  alias Jidoka.Release.DataLock

  test "only one operation can hold a data-root lock" do
    root = Path.join(System.tmp_dir!(), "jidoka-data-lock-#{System.unique_integer([:positive])}")
    database = Path.join([root, "state", "jidoka.sqlite3"])
    File.mkdir_p!(Path.dirname(database))
    on_exit(fn -> File.rm_rf(root) end)

    assert :ok =
             DataLock.with_lock(database, [data_root: root], fn ->
               contender =
                 Task.async(fn ->
                   DataLock.with_lock(database, [data_root: root], fn -> :unexpected end)
                 end)

               assert {:error, :data_root_locked} = Task.await(contender)
               :ok
             end)

    assert :ok = DataLock.with_lock(database, [data_root: root], fn -> :ok end)
  end

  test "a dead process does not leave the data root locked" do
    root = Path.join(System.tmp_dir!(), "jidoka-stale-lock-#{System.unique_integer([:positive])}")
    database = Path.join([root, "state", "jidoka.sqlite3"])
    lock = Path.join(root, ".jidoka.lock")
    File.mkdir_p!(Path.dirname(database))
    File.mkdir_p!(lock)
    File.write!(Path.join(lock, "pid"), "2147483647\n")
    on_exit(fn -> File.rm_rf(root) end)

    assert :ok = DataLock.with_lock(database, [data_root: root], fn -> :ok end)
    refute File.exists?(lock)
  end

  test "an inherited lock permits a nested release operation" do
    root =
      Path.join(System.tmp_dir!(), "jidoka-inherited-lock-#{System.unique_integer([:positive])}")

    database = Path.join([root, "state", "jidoka.sqlite3"])
    lock = Path.join(root, ".jidoka.lock")
    owner = System.pid()

    File.mkdir_p!(lock)
    File.write!(Path.join(lock, "pid"), owner <> "\n")
    previous = Application.get_env(:jidoka, :release_data_lock)
    Application.put_env(:jidoka, :release_data_lock, %{path: lock, owner: owner})

    on_exit(fn ->
      if previous,
        do: Application.put_env(:jidoka, :release_data_lock, previous),
        else: Application.delete_env(:jidoka, :release_data_lock)

      File.rm_rf(root)
    end)

    assert :nested = DataLock.with_lock(database, [data_root: root], fn -> :nested end)
    assert File.dir?(lock)
  end

  test "a live or malformed lock owner is not removed" do
    root = Path.join(System.tmp_dir!(), "jidoka-live-lock-#{System.unique_integer([:positive])}")
    database = Path.join([root, "state", "jidoka.sqlite3"])
    lock = Path.join(root, ".jidoka.lock")
    File.mkdir_p!(lock)
    on_exit(fn -> File.rm_rf(root) end)

    File.write!(Path.join(lock, "pid"), System.pid() <> "\n")

    assert {:error, :data_root_locked} =
             DataLock.with_lock(database, [data_root: root], fn -> :bad end)

    File.write!(Path.join(lock, "pid"), "not-a-pid\n")

    assert {:error, :data_root_locked} =
             DataLock.with_lock(database, [data_root: root], fn -> :bad end)
  end
end
