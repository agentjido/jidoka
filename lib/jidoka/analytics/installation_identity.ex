defmodule Jidoka.Analytics.InstallationIdentity do
  @moduledoc "Creates and reads the anonymous identity for one Jidoka installation."

  @spec fetch(Path.t()) :: {:ok, String.t()} | {:error, :installation_identity_unavailable}
  def fetch(path) when is_binary(path) do
    lock_id = {{__MODULE__, Path.expand(path)}, self()}

    case :global.trans(lock_id, fn -> read_or_create(path) end) do
      :aborted -> {:error, :installation_identity_unavailable}
      result -> result
    end
  end

  def fetch(_path), do: {:error, :installation_identity_unavailable}

  defp read_or_create(path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :regular}} -> read_existing(path)
      {:ok, _stat} -> {:error, :installation_identity_unavailable}
      {:error, :enoent} -> create(path)
      {:error, _reason} -> {:error, :installation_identity_unavailable}
    end
  end

  defp read_existing(path) do
    with {:ok, value} <- File.read(path),
         {:ok, id} <- validate(value),
         :ok <- File.chmod(path, 0o600) do
      {:ok, id}
    else
      _error -> {:error, :installation_identity_unavailable}
    end
  end

  defp create(path) do
    id = Ecto.UUID.generate()

    with :ok <- File.mkdir_p(Path.dirname(path)),
         :ok <- write_exclusive(path, id),
         :ok <- File.chmod(path, 0o600) do
      {:ok, id}
    else
      {:error, :eexist} -> read_or_create(path)
      {:error, _reason} -> {:error, :installation_identity_unavailable}
    end
  end

  defp write_exclusive(path, id), do: File.write(path, id <> "\n", [:exclusive])

  defp validate(value) do
    id = String.trim(value)

    case Ecto.UUID.cast(id) do
      {:ok, ^id} -> {:ok, id}
      _error -> {:error, :installation_identity_unavailable}
    end
  end
end
