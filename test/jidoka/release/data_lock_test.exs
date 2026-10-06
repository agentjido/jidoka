defmodule Jidoka.Release.DataLockTest do
  use ExUnit.Case, async: true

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
end
