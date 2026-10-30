defmodule Jidoka.Storage.Filesystems do
  @moduledoc "Builds Jido VFS handles from named Jidoka storage configuration."

  @type name :: atom()
  @type spec :: %{required(:adapter) => module(), optional(:adapter_opts) => keyword()}

  @spec fetch(name()) :: {:ok, Jido.VFS.filesystem()} | {:error, term()}
  def fetch(name) when is_atom(name) do
    with {:ok, spec} <- spec(name) do
      Jido.VFS.safe_configure(spec.adapter, Map.get(spec, :adapter_opts, []))
    end
  end

  @spec workspace_options() :: {:ok, keyword()} | {:error, term()}
  def workspace_options do
    with {:ok, spec} <- spec(:workspace) do
      {:ok,
       [
         adapter: spec.adapter,
         adapter_opts: Map.get(spec, :adapter_opts, [])
       ]}
    end
  end

  defp spec(name) do
    with {:ok, filesystems} <- Application.fetch_env(:jidoka, :filesystems),
         true <- is_map(filesystems),
         {:ok, %{adapter: adapter} = spec} when is_atom(adapter) <- Map.fetch(filesystems, name),
         adapter_opts when is_list(adapter_opts) <- Map.get(spec, :adapter_opts, []) do
      {:ok, spec}
    else
      :error -> {:error, {:unknown_filesystem, name}}
      false -> {:error, :invalid_filesystem_configuration}
      _invalid -> {:error, {:invalid_filesystem_configuration, name}}
    end
  end
end
