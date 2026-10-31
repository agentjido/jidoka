defmodule Jidoka.Storage.ObjectStoreTest do
  use ExUnit.Case, async: false

  alias Jidoka.Storage.ObjectStore
  alias Jidoka.Storage.ObjectStore.Ref

  test "stores immutable bytes by their SHA-256 digest" do
    content = "object-store-#{Ecto.UUID.generate()}"

    assert {:ok, %Ref{} = ref} = ObjectStore.put(content)
    assert ref.key == "objects/sha256/" <> String.replace_prefix(ref.digest, "sha256:", "")
    assert ref.size == byte_size(content)
    assert {:ok, ^content} = ObjectStore.get(ref)
    assert :ok = ObjectStore.delete(ref)
  end

  test "refuses bytes that do not match the reference" do
    content = "object-store-#{Ecto.UUID.generate()}"
    assert {:ok, %Ref{} = ref} = ObjectStore.put(content)

    invalid = %{ref | digest: "sha256:" <> String.duplicate("0", 64)}

    assert {:error, {:integrity_error, _expected, _actual}} = ObjectStore.get(invalid)
    assert :ok = ObjectStore.delete(ref)
  end

  test "rejects malformed references without reading the backend" do
    assert {:error, :invalid_reference} =
             ObjectStore.get(%Ref{key: "objects/invalid", digest: "invalid", size: 1})

    assert {:error, :invalid_reference} = ObjectStore.get(:not_a_reference)
    assert {:error, :invalid_reference} = ObjectStore.delete(%Ref{key: "", digest: "", size: -1})
  end

  test "detects a size mismatch" do
    content = "object-store-#{Ecto.UUID.generate()}"
    assert {:ok, %Ref{} = ref} = ObjectStore.put(content)

    invalid = %{ref | size: ref.size + 1}

    assert {:error, {:size_mismatch, expected, actual}} = ObjectStore.get(invalid)
    assert expected == ref.size + 1
    assert actual == ref.size
    assert :ok = ObjectStore.delete(ref)
  end

  test "rejects invalid content and options" do
    assert {:error, :invalid_content} = ObjectStore.put([:not_iodata])
    assert {:error, :invalid_options} = ObjectStore.put("bytes", [:not_a_keyword])
    assert {:error, :invalid_options} = ObjectStore.get(:invalid, [:not_a_keyword])
  end
end
