defmodule Jidoka.Storage.ObjectStoreTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Jidoka.Storage.ObjectStore
  alias Jidoka.Storage.ObjectStore.Backend.VFS
  alias Jidoka.Storage.ObjectStore.Ref

  @tag :unit
  @tag :tmp_dir
  test "publishes complete bytes in an isolated object filesystem", %{tmp_dir: root} do
    with_local_filesystem(root)
    content = "object-store payload"

    assert {:ok, %Ref{} = ref} = ObjectStore.put(content)
    path = Path.join(root, ref.key)
    assert File.read!(path) == content
    assert File.ls!(Path.dirname(path)) == [Path.basename(path)]
    assert :ok = Jidoka.Storage.put_object(content)

    assert {:ok, ^content} =
             Jidoka.Storage.get_object(Jidoka.Storage.object_digest(content), ref.size)

    assert :ok = ObjectStore.delete(ref)
    refute File.exists?(path)
  end

  @tag :unit
  @tag :tmp_dir
  test "removes the staged object if the adapter cannot publish it", %{tmp_dir: root} do
    with_local_filesystem(root)
    content = "object to stage"
    path = Path.join([root, "objects", "sha256", ObjectStore.digest(content)])
    File.mkdir_p!(path)
    File.write!(Path.join(path, "preserve"), "previous data")

    assert {:error, _reason} = ObjectStore.put(content)
    assert File.ls!(Path.dirname(path)) == [Path.basename(path)]
    assert File.read!(Path.join(path, "preserve")) == "previous data"
  end

  @tag :unit
  test "addresses the full content by SHA-256 and passes storage options to the backend" do
    content = "artifact payload"
    digest = :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)
    key = "objects/sha256/" <> digest
    size = byte_size(content)

    expect(VFS, :put, fn _backend, ^key, ^content, [content_type: "text/plain"] -> :ok end)
    expect(VFS, :get, fn _backend, ^key, [] -> {:ok, content} end)
    expect(VFS, :delete, fn _backend, ^key, [] -> :ok end)

    assert {:ok, %Ref{key: ^key, size: ^size} = ref} =
             ObjectStore.put(["artifact ", "payload"], content_type: "text/plain")

    assert ref.digest == "sha256:" <> digest
    assert {:ok, ^content} = ObjectStore.get_by_digest(digest, size)
    assert :ok = ObjectStore.delete(ref)
  end

  @tag :unit
  test "rejects data that does not match the stored digest or size" do
    content = "payload"
    digest = "sha256:" <> ObjectStore.digest(content)
    ref = %Ref{key: "objects/payload", digest: digest, size: byte_size(content)}

    expect(VFS, :get, fn _backend, "objects/payload", [] -> {:ok, "changed"} end)
    assert {:error, {:integrity_error, expected, actual}} = ObjectStore.get(ref)
    assert digest == "sha256:" <> expected
    assert actual == ObjectStore.digest("changed")

    expect(VFS, :get, fn _backend, "objects/payload", [] -> {:ok, content} end)
    size = byte_size(content)
    expected_size = size + 1

    assert {:error, {:size_mismatch, ^expected_size, ^size}} =
             ObjectStore.get(%{ref | size: expected_size})
  end

  @tag :unit
  test "preserves storage errors and rejects invalid requests before accessing the backend" do
    ref = %Ref{key: "objects/valid", digest: "sha256:" <> String.duplicate("0", 64), size: 1}
    expect(VFS, :get, fn _, "objects/valid", [] -> {:error, :unavailable} end)
    assert {:error, :unavailable} = ObjectStore.get(ref)

    reject(VFS, :get, 3)
    reject(VFS, :delete, 3)
    reject(VFS, :put, 4)

    assert {:error, :invalid_reference} = ObjectStore.get(%{ref | digest: "invalid"})
    assert {:error, :invalid_reference} = ObjectStore.get(:not_a_reference)
    assert {:error, :invalid_reference} = ObjectStore.delete(%{ref | size: -1})
    assert {:error, :invalid_reference} = ObjectStore.delete(:not_a_reference)
    assert {:error, :invalid_content} = ObjectStore.put([:not_iodata])
    assert {:error, :invalid_options} = ObjectStore.put("bytes", [:not_a_keyword])
    assert {:error, :invalid_options} = ObjectStore.get(:invalid, [:not_a_keyword])
    assert {:error, :invalid_options} = ObjectStore.delete(ref, [:not_a_keyword])
  end

  defp with_local_filesystem(root) do
    # Keep the backend under test while making its filesystem unique to each case.
    previous = Application.fetch_env(:jidoka, :filesystems)

    Application.put_env(:jidoka, :filesystems, %{
      objects: %{adapter: Jido.VFS.Adapter.Local, adapter_opts: [prefix: root]}
    })

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:jidoka, :filesystems, value)
        :error -> Application.delete_env(:jidoka, :filesystems)
      end
    end)
  end
end
