defmodule Jidoka.Storage.FilesystemsTest do
  use ExUnit.Case, async: false

  @moduletag :unit

  alias Jidoka.Storage.Filesystems

  setup do
    original = Application.get_env(:jidoka, :filesystems)

    on_exit(fn ->
      if original do
        Application.put_env(:jidoka, :filesystems, original)
      else
        Application.delete_env(:jidoka, :filesystems)
      end
    end)

    :ok
  end

  test "returns workspace options through the storage facade" do
    Application.put_env(:jidoka, :filesystems, %{
      workspace: %{adapter: Jido.VFS.Adapter.InMemory, adapter_opts: [name: :workspace]}
    })

    assert {:ok, [adapter: Jido.VFS.Adapter.InMemory, adapter_opts: [name: :workspace]]} =
             Jidoka.Storage.workspace_options()

    assert {:ok, _filesystem} = Filesystems.fetch(:workspace)
  end

  test "resolves adapter options from an MFA" do
    Application.put_env(:jidoka, :filesystems, %{
      workspace: %{
        adapter: Jido.VFS.Adapter.InMemory,
        adapter_opts: {__MODULE__, :adapter_options, []}
      }
    })

    assert {:ok, [adapter: Jido.VFS.Adapter.InMemory, adapter_opts: [name: :workspace]]} =
             Filesystems.workspace_options()
  end

  test "rejects unknown and malformed filesystem configuration" do
    Application.put_env(:jidoka, :filesystems, %{})
    assert {:error, {:unknown_filesystem, :workspace}} = Filesystems.workspace_options()

    Application.put_env(:jidoka, :filesystems, :invalid)
    assert {:error, :invalid_filesystem_configuration} = Filesystems.workspace_options()

    Application.put_env(:jidoka, :filesystems, %{
      workspace: %{adapter: Jido.VFS.Adapter.InMemory, adapter_opts: [:invalid]}
    })

    assert {:error, :invalid_adapter_options} = Filesystems.workspace_options()
  end

  test "rejects an invalid adapter options MFA" do
    Application.put_env(:jidoka, :filesystems, %{
      workspace: %{
        adapter: Jido.VFS.Adapter.InMemory,
        adapter_opts: {__MODULE__, :missing_options, []}
      }
    })

    assert {:error, :invalid_adapter_options} = Filesystems.workspace_options()
  end

  @tag :tmp_dir
  test "uses the test data root for the default local object store", %{tmp_dir: root} do
    previous = Application.fetch_env(:jidoka, :data_root)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:jidoka, :data_root, value)
        :error -> Application.delete_env(:jidoka, :data_root)
      end
    end)

    Application.delete_env(:jidoka, :filesystems)
    Application.put_env(:jidoka, :data_root, root)

    assert {:ok, [adapter: Jido.VFS.Adapter.InMemory, adapter_opts: []]} =
             Filesystems.workspace_options()

    assert {:ok, {Jido.VFS.Adapter.Local, _config}} = Filesystems.fetch(:objects)

    Application.delete_env(:jidoka, :data_root)
    assert {:error, {:unknown_filesystem, :objects}} = Filesystems.fetch(:objects)
  end

  test "preserves a configuration error from the selected adapter options" do
    for {options, expected} <- [
          {{__MODULE__, :unavailable_options, []}, :unavailable},
          {{__MODULE__, :malformed_options, []}, {:invalid_adapter_options, :invalid}},
          {nil, :invalid_adapter_options}
        ] do
      Application.put_env(:jidoka, :filesystems, %{
        workspace: %{adapter: Jido.VFS.Adapter.InMemory, adapter_opts: options}
      })

      assert {:error, ^expected} = Filesystems.workspace_options()
    end
  end

  def unavailable_options, do: {:error, :unavailable}
  def malformed_options, do: :invalid

  def adapter_options, do: {:ok, [name: :workspace]}
end
