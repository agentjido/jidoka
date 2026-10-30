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
end
