defmodule Jidoka.Storage.Checkpoints do
  @moduledoc false

  alias Jidoka.Storage.Checkpoints.{Domain, Record}
  alias Jidoka.Storage.Database
  import Ecto.Query, only: [from: 2]

  @adapter {AshJido.Persistence.Adapter, resource: Record}

  @doc "Returns the checkpoint adapter used by Jido."
  @spec adapter() :: {module(), keyword()}
  def adapter, do: @adapter

  @doc "Writes checkpoints if all expected tokens match."
  def compare_and_swap_all(@adapter, writes) do
    repo = Database.repo()

    repo.transact(fn ->
      swap_all(repo, writes)
    end)
    |> case do
      {:ok, :committed} -> :ok
      {:error, _reason} = error -> error
    end
  rescue
    _error -> {:error, :checkpoint_transaction_failed}
  end

  def compare_and_swap_all({adapter, opts}, writes) do
    if function_exported?(adapter, :compare_and_swap_all, 2) do
      adapter.compare_and_swap_all(writes, opts)
    else
      {:error, :checkpoint_transaction_not_supported}
    end
  end

  # A duplicate must report zero writes without raising inside the transaction.
  defp swap(repo, key, :not_found, bytes) do
    {count, _} =
      repo.insert_all(Record, [%{key: key, value: bytes, write_token: write_token()}],
        on_conflict: :nothing,
        conflict_target: [:key]
      )

    swap_result(count)
  end

  defp swap(repo, key, expected, bytes) do
    {column, value} =
      case expected do
        {:token, token} -> {:write_token, token}
        bytes when is_binary(bytes) -> {:value, bytes}
      end

    query = from(record in Record, where: record.key == ^key and field(record, ^column) == ^value)
    {count, _} = repo.update_all(query, set: [value: bytes, write_token: write_token()])
    swap_result(count)
  end

  defp swap_result(1), do: :ok
  defp swap_result(0), do: {:error, :conflict}

  defp write_token, do: :crypto.strong_rand_bytes(16)

  def usage do
    query =
      from record in Record,
        select: %{
          count: count(),
          bytes: sum(fragment("length(?)", record.value)),
          largest_bytes: max(fragment("length(?)", record.value))
        }

    {:ok, Database.repo().one!(query)}
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :checkpoint_read_failed}
  end

  @doc false
  def page(prefix, cursor, limit) do
    upper = prefix <> <<255>>
    lower = cursor || prefix

    query =
      from record in Record,
        where: record.key > ^lower and record.key < ^upper,
        order_by: record.key,
        limit: ^(limit + 1),
        select: {record.key, record.value}

    {page, rest} = query |> Database.repo().all() |> Enum.split(limit)
    next = if rest != [], do: page |> List.last() |> elem(0)
    {:ok, page, next}
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :checkpoint_read_failed}
  end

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

  defp swap_all(repo, writes) do
    Enum.reduce_while(writes, {:ok, :committed}, fn {key, expected, bytes}, success ->
      case swap(repo, key, expected, bytes) do
        :ok -> {:cont, success}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end
end
