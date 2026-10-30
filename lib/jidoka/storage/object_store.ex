defmodule Jidoka.Storage.ObjectStore do
  @moduledoc "Content-addressed storage for immutable bytes."

  alias Jidoka.Storage.ObjectStore.Ref

  @type error :: {:error, term()}

  @spec put(iodata(), keyword()) :: {:ok, Ref.t()} | error()
  def put(content, opts \\ []) when is_list(opts) do
    with {:ok, bytes} <- to_bytes(content),
         {backend, backend_opts, key_prefix} <- configuration(),
         digest <- digest(bytes),
         key <- String.trim_trailing(key_prefix, "/") <> "/" <> digest,
         :ok <- backend.put(backend_opts, key, bytes, opts) do
      {:ok,
       %Ref{
         key: key,
         digest: "sha256:" <> digest,
         size: byte_size(bytes)
       }}
    end
  end

  @spec get(Ref.t(), keyword()) :: {:ok, binary()} | error()
  def get(%Ref{} = ref, opts \\ []) when is_list(opts) do
    {backend, backend_opts, _key_prefix} = configuration()

    with {:ok, bytes} <- backend.get(backend_opts, ref.key, opts),
         :ok <- verify(ref, bytes) do
      {:ok, bytes}
    end
  end

  @spec delete(Ref.t(), keyword()) :: :ok | error()
  def delete(%Ref{} = ref, opts \\ []) when is_list(opts) do
    {backend, backend_opts, _key_prefix} = configuration()
    backend.delete(backend_opts, ref.key, opts)
  end

  defp configuration do
    config = Application.fetch_env!(:jidoka, __MODULE__)

    {
      Keyword.fetch!(config, :backend),
      Keyword.fetch!(config, :backend_opts),
      Keyword.fetch!(config, :key_prefix)
    }
  end

  defp to_bytes(content) do
    {:ok, IO.iodata_to_binary(content)}
  rescue
    ArgumentError -> {:error, :invalid_content}
  end

  defp verify(%Ref{digest: "sha256:" <> expected, size: size}, bytes) do
    actual = digest(bytes)

    if actual == expected and byte_size(bytes) == size do
      :ok
    else
      {:error, {:integrity_error, expected, actual}}
    end
  end

  defp digest(bytes) do
    bytes
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end
end
