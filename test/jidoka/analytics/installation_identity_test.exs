defmodule Jidoka.Analytics.InstallationIdentityTest do
  use ExUnit.Case, async: true

  alias Jidoka.Analytics.InstallationIdentity

  setup do
    root =
      Path.join(
        System.tmp_dir!(),
        "jidoka-analytics-identity-#{System.unique_integer([:positive])}"
      )

    on_exit(fn -> File.rm_rf(root) end)
    {:ok, path: Path.join(root, "installation_id")}
  end

  test "creates one private and stable anonymous identity", %{path: path} do
    assert {:ok, id} = InstallationIdentity.fetch(path)
    assert {:ok, ^id} = InstallationIdentity.fetch(path)
    assert {:ok, ^id} = Ecto.UUID.cast(id)
    assert {:ok, contents} = File.read(path)
    assert String.trim(contents) == id
    assert {:ok, stat} = File.stat(path)
    assert Bitwise.band(stat.mode, 0o777) == 0o600
  end

  test "returns one identity during concurrent first access", %{path: path} do
    results =
      1..20
      |> Task.async_stream(
        fn _index -> InstallationIdentity.fetch(path) end,
        timeout: :infinity
      )
      |> Enum.map(fn {:ok, {:ok, id}} -> id end)

    assert [_id] = Enum.uniq(results)
  end

  test "does not expose or replace invalid identity file content", %{path: path} do
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, "private invalid content")

    assert {:error, :installation_identity_unavailable} = InstallationIdentity.fetch(path)
    assert {:ok, "private invalid content"} = File.read(path)
  end

  test "rejects invalid paths and non-regular targets", %{path: path} do
    assert {:error, :installation_identity_unavailable} = InstallationIdentity.fetch(:invalid)

    File.mkdir_p!(path)
    assert {:error, :installation_identity_unavailable} = InstallationIdentity.fetch(path)

    parent_file = path <> "-parent"
    File.write!(parent_file, "not a directory")

    assert {:error, :installation_identity_unavailable} =
             InstallationIdentity.fetch(Path.join(parent_file, "installation_id"))
  end
end
