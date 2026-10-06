defmodule JidokaTest.FailingPersistenceAdapter do
  @moduledoc false

  @behaviour Jido.Persistence.Adapter

  def validate_options(opts), do: Jido.Persistence.ETS.validate_options(opts)

  def get(key, opts) do
    case Agent.get(Keyword.fetch!(opts, :control), & &1) do
      :ok -> Jido.Persistence.ETS.get(key, opts)
      {:write_error, _reason} -> Jido.Persistence.ETS.get(key, opts)
      {:read_error, reason} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  def put(key, value, opts) do
    case Agent.get(Keyword.fetch!(opts, :control), & &1) do
      :ok -> Jido.Persistence.ETS.put(key, value, opts)
      {:read_error, _reason} -> Jido.Persistence.ETS.put(key, value, opts)
      {:write_error, reason} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  def compare_and_swap(key, expected, value, opts) do
    case Agent.get(Keyword.fetch!(opts, :control), & &1) do
      :ok -> Jido.Persistence.ETS.compare_and_swap(key, expected, value, opts)
      {:read_error, _reason} -> Jido.Persistence.ETS.compare_and_swap(key, expected, value, opts)
      {:write_error, reason} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  defdelegate delete(key, opts), to: Jido.Persistence.ETS
end
