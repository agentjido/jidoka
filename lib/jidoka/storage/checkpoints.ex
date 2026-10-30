defmodule Jidoka.Storage.Checkpoints do
  @moduledoc "Jido checkpoint persistence through the selected SQL database."

  alias Jidoka.Storage.Checkpoints.{Domain, Record}

  @adapter {AshJido.Persistence.Adapter, resource: Record}

  @spec adapter() :: {module(), keyword()}
  def adapter, do: @adapter

  @doc false
  @spec records() :: {:ok, [map()]} | {:error, term()}
  def records do
    Record
    |> Ash.read(action: :ash_jido_persistence_read, domain: Domain, authorize?: false)
    |> case do
      {:ok, records} ->
        records =
          records
          |> Enum.map(&Map.take(&1, [:key, :value, :write_token]))
          |> Enum.sort_by(& &1.key)

        {:ok, records}

      {:error, error} ->
        {:error, error}
    end
  end
end
