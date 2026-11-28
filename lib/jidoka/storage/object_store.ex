defmodule Jidoka.Storage.ObjectStore do
  @moduledoc false

  alias Jidoka.Storage.ObjectStore.Ref

  @type error :: {:error, term()}

  @doc "Stores an object and returns its storage reference."
  @spec put(iodata(), keyword()) :: {:ok, Ref.t()} | error()
  def put(content, opts \\ []) do
    with :ok <- validate_options(opts),
         {:ok, bytes} <- to_bytes(content),
         {backend, backend_opts, key_prefix} <- configuration(),
         ref <- reference(key_prefix, digest(bytes), byte_size(bytes)),
         :ok <- backend.put(backend_opts, ref.key, bytes, opts) do
      {:ok, ref}
    end
  end

  @doc "Reads an object by its content digest."
  def get_by_digest(digest, size) when is_binary(digest) do
    {_backend, _backend_opts, prefix} = configuration()
    get(reference(prefix, digest, size))
  end

  @doc "Reads an object by its storage reference."
  @spec get(Ref.t(), keyword()) :: {:ok, binary()} | error()
  def get(ref, opts \\ [])

  def get(%Ref{} = ref, opts) do
    with :ok <- validate_options(opts),
         :ok <- validate_ref(ref),
         {backend, backend_opts, _key_prefix} <- configuration(),
         {:ok, bytes} <- backend.get(backend_opts, ref.key, opts),
         :ok <- verify(ref, bytes) do
      {:ok, bytes}
    end
  end

  def get(_ref, opts) do
    with :ok <- validate_options(opts), do: {:error, :invalid_reference}
  end

  @doc "Deletes an object by its storage reference."
  @spec delete(Ref.t(), keyword()) :: :ok | error()
  def delete(ref, opts \\ [])

  def delete(%Ref{} = ref, opts) do
    with :ok <- validate_options(opts),
         :ok <- validate_ref(ref),
         {backend, backend_opts, _key_prefix} <- configuration() do
      backend.delete(backend_opts, ref.key, opts)
    end
  end

  def delete(_ref, opts) do
    with :ok <- validate_options(opts), do: {:error, :invalid_reference}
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

    cond do
      actual != expected -> {:error, {:integrity_error, expected, actual}}
      byte_size(bytes) != size -> {:error, {:size_mismatch, size, byte_size(bytes)}}
      true -> :ok
    end
  end

  defp validate_options(options) do
    if Keyword.keyword?(options), do: :ok, else: {:error, :invalid_options}
  end

  defp validate_ref(%Ref{key: key, digest: "sha256:" <> digest, size: size})
       when is_binary(key) and key != "" and is_integer(size) and size >= 0 do
    if String.match?(digest, ~r/\A[0-9a-f]{64}\z/), do: :ok, else: {:error, :invalid_reference}
  end

  defp validate_ref(_ref), do: {:error, :invalid_reference}

  defp reference(prefix, digest, size) do
    %Ref{
      key: String.trim_trailing(prefix, "/") <> "/" <> digest,
      digest: "sha256:" <> digest,
      size: size
    }
  end

  @doc "Calculates the content digest for an object."
  def digest(bytes) do
    bytes
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end
end
