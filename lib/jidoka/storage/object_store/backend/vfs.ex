defmodule Jidoka.Storage.ObjectStore.Backend.VFS do
  @moduledoc false

  @behaviour Jidoka.Storage.ObjectStore.Backend

  alias Jidoka.Storage.Filesystems

  @impl true
  def put(config, key, bytes, opts) do
    with {:ok, filesystem} <- filesystem(config) do
      write_opts = Keyword.merge(opts, config[:write_opts] || [])
      write(filesystem, key, bytes, write_opts)
    end
  end

  # Publish only complete objects on the local filesystem.
  defp write({Jido.VFS.Adapter.Local, _config} = filesystem, key, bytes, opts) do
    temporary_key = key <> "." <> Jido.Id.uuid7() <> ".tmp"

    with :ok <- Jido.VFS.write(filesystem, temporary_key, bytes, opts),
         :ok <- Jido.VFS.move(filesystem, temporary_key, key) do
      :ok
    else
      {:error, _reason} = error ->
        _ = Jido.VFS.delete(filesystem, temporary_key)
        error
    end
  end

  defp write(filesystem, key, bytes, opts), do: Jido.VFS.write(filesystem, key, bytes, opts)

  @impl true
  def get(config, key, _opts) do
    with {:ok, filesystem} <- filesystem(config) do
      Jido.VFS.read(filesystem, key)
    end
  end

  @impl true
  def delete(config, key, _opts) do
    with {:ok, filesystem} <- filesystem(config) do
      Jido.VFS.delete(filesystem, key)
    end
  end

  defp filesystem(config) do
    config
    |> Keyword.fetch!(:filesystem)
    |> Filesystems.fetch()
  end
end
