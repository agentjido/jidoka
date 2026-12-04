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

  def adapter_options, do: {:ok, [name: :workspace]}
end
