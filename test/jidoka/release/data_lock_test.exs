defmodule Jidoka.Release.DataLockTest do
  use ExUnit.Case, async: false

  alias Jidoka.Release.DataLock

  @moduletag :unit
  @moduletag :tmp_dir

  setup %{tmp_dir: root} do
    database = Path.join([root, "state", "jidoka.sqlite3"])
    File.mkdir_p!(Path.dirname(database))
    %{root: root, database: database, lock: Path.join(root, ".jidoka.lock")}
  end

  test "only one operation can hold a data-root lock", %{root: root, database: database} do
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

  test "a dead process does not leave the data root locked", %{
    root: root,
    database: database,
    lock: lock
  } do
    File.mkdir_p!(lock)
    File.write!(Path.join(lock, "pid"), "2147483647\n")

    assert :ok = DataLock.with_lock(database, [data_root: root], fn -> :ok end)
    refute File.exists?(lock)
  end

  test "an inherited lock permits a nested release operation", %{
    root: root,
    database: database,
    lock: lock
  } do
    owner = System.pid()

    File.mkdir_p!(lock)
    File.write!(Path.join(lock, "pid"), owner <> "\n")
    previous = Application.get_env(:jidoka, :release_data_lock)
    Application.put_env(:jidoka, :release_data_lock, %{path: lock, owner: owner})

    on_exit(fn ->
      if previous,
        do: Application.put_env(:jidoka, :release_data_lock, previous),
        else: Application.delete_env(:jidoka, :release_data_lock)
    end)

    assert :nested = DataLock.with_lock(database, [data_root: root], fn -> :nested end)
    assert File.dir?(lock)
  end

  test "a live or malformed lock owner is not removed", %{
    root: root,
    database: database,
    lock: lock
  } do
    File.mkdir_p!(lock)

    File.write!(Path.join(lock, "pid"), System.pid() <> "\n")

    assert {:error, :data_root_locked} =
             DataLock.with_lock(database, [data_root: root], fn -> :bad end)

    File.write!(Path.join(lock, "pid"), "not-a-pid\n")

    assert {:error, :data_root_locked} =
             DataLock.with_lock(database, [data_root: root], fn -> :bad end)
  end

  test "releases the lock if the protected operation fails", %{
    root: root,
    database: database,
    lock: lock
  } do
    assert_raise RuntimeError, "operation failed", fn ->
      DataLock.with_lock(database, [data_root: root], fn -> raise "operation failed" end)
    end

    refute File.exists?(lock)
    assert :ok = DataLock.with_lock(database, [data_root: root], fn -> :ok end)
  end
end
