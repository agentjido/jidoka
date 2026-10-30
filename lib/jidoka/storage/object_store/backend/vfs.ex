defmodule Jidoka.Storage.ObjectStore.Backend.VFS do
  @moduledoc false

  @behaviour Jidoka.Storage.ObjectStore.Backend

  alias Jidoka.Storage.Filesystems

  @impl true
  def put(config, key, bytes, opts) do
    with {:ok, filesystem} <- filesystem(config) do
      write_opts = Keyword.merge(opts, config[:write_opts] || [])
      Jido.VFS.write(filesystem, key, bytes, write_opts)
    end
  end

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
