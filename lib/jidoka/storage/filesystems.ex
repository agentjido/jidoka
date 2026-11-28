defmodule Jidoka.Storage.Filesystems do
  @moduledoc false

  @type name :: atom()
  @type adapter_options :: keyword() | {module(), atom(), [term()]}
  @type spec :: %{required(:adapter) => module(), optional(:adapter_opts) => adapter_options()}

  @doc "Gets the configured filesystem by name."
  @spec fetch(name()) :: {:ok, Jido.VFS.filesystem()} | {:error, term()}
  def fetch(name) when is_atom(name) do
    with {:ok, spec} <- spec(name),
         {:ok, adapter_opts} <- resolve_adapter_options(Map.get(spec, :adapter_opts, [])) do
      Jido.VFS.safe_configure(spec.adapter, adapter_opts)
    end
  end

  @doc "Gets the filesystem options for a Realm workspace."
  @spec workspace_options() :: {:ok, keyword()} | {:error, term()}
  def workspace_options do
    with {:ok, spec} <- spec(:workspace),
         {:ok, adapter_opts} <- resolve_adapter_options(Map.get(spec, :adapter_opts, [])) do
      {:ok,
       [
         adapter: spec.adapter,
         adapter_opts: adapter_opts
       ]}
    end
  end

  defp spec(name) do
    with {:ok, filesystems} <- filesystems(),
         true <- is_map(filesystems),
         {:ok, %{adapter: adapter} = spec} when is_atom(adapter) <- Map.fetch(filesystems, name) do
      {:ok, spec}
    else
      :error -> {:error, {:unknown_filesystem, name}}
      false -> {:error, :invalid_filesystem_configuration}
      _invalid -> {:error, {:invalid_filesystem_configuration, name}}
    end
  end

  defp filesystems do
    case Application.fetch_env(:jidoka, :filesystems) do
      :error -> local_filesystems(Application.get_env(:jidoka, :data_root))
      result -> result
    end
  end

  defp local_filesystems(root) when is_binary(root) do
    {:ok,
     %{
       workspace: %{adapter: Jido.VFS.Adapter.InMemory},
       objects: %{
         adapter: Jido.VFS.Adapter.Local,
         adapter_opts: [prefix: Path.join([root, "stores", "objects"])]
       }
     }}
  end

  defp local_filesystems(_root), do: :error

  defp resolve_adapter_options(options) when is_list(options) do
    if Keyword.keyword?(options), do: {:ok, options}, else: {:error, :invalid_adapter_options}
  end

  defp resolve_adapter_options({module, function, arguments})
       when is_atom(module) and is_atom(function) and is_list(arguments) do
    with {:module, _module} <- Code.ensure_loaded(module),
         true <- function_exported?(module, function, length(arguments)) do
      case apply(module, function, arguments) do
        {:ok, options} when is_list(options) -> resolve_adapter_options(options)
        {:error, _reason} = error -> error
        other -> {:error, {:invalid_adapter_options, other}}
      end
    else
      _invalid -> {:error, :invalid_adapter_options}
    end
  end

  defp resolve_adapter_options(_options), do: {:error, :invalid_adapter_options}
end
