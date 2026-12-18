defmodule JidokaTest.Load.ObservedStore do
  @moduledoc false
  @behaviour Jido.Persistence.Store

  alias Jido.Persistence.ETS

  @table :jidoka_load_records

  def new do
    stats = :ets.new(:load_store_stats, [:set, :public])

    {backend, delegate} =
      case System.get_env("JIDOKA_LOAD_STORE", "memory") do
        "memory" ->
          :ets.new(@table, [:named_table, :public, :ordered_set])
          {:memory, {ETS, table: :jidoka_load}}

        "db" ->
          {:db, Jidoka.Storage.checkpoint_adapter()}

        value ->
          raise ArgumentError, "Set JIDOKA_LOAD_STORE to memory or db. Got #{inspect(value)}."
      end

    {__MODULE__, stats: stats, backend: backend, delegate: delegate}
  end

  @impl true
  def validate_options(opts) do
    {adapter, inner} = Keyword.fetch!(opts, :delegate)
    adapter.validate_options(inner)
  end

  # The next-Turn probe replaces only its own ETS Session between trials.
  def discard_fixture_session({__MODULE__, opts}, id) do
    :memory = opts[:backend]
    true = :ets.info(@table, :owner) == self()
    head = "jidoka:runtime:session:v1:" <> id
    blocks = "jidoka:runtime:session:block:v1:" <> Base.url_encode64(id, padding: false) <> ":"

    for {key, _} <- :ets.tab2list(@table), key == head or String.starts_with?(key, blocks) do
      :ets.delete(@table, key)
      :ets.delete(opts[:stats], {:record, key})
    end

    :ok
  end

  @impl true
  def get(key, opts) do
    {adapter, inner} = opts[:delegate]
    result = adapter.get(key, inner)

    size =
      case result do
        {:ok, bytes} -> byte_size(bytes)
        {:ok, bytes, _token} -> byte_size(bytes)
        {:error, _reason} -> 0
      end

    count(opts[:stats], family(key), :reads, size)
    result
  end

  @impl true
  def compare_and_swap(key, expected, bytes, opts) do
    {adapter, inner} = opts[:delegate]

    with :ok <- adapter.compare_and_swap(key, expected, bytes, inner) do
      record_write(opts[:stats], key, bytes)
      :ok
    end
  end

  def compare_and_swap_all(writes, opts) do
    result =
      case opts[:backend] do
        :db -> Jidoka.Storage.compare_and_swap_checkpoints(opts[:delegate], writes)
        :memory -> swap_many_in_ets(writes)
      end

    with :ok <- result do
      for {key, _expected, bytes} <- writes, do: record_write(opts[:stats], key, bytes)
      :ok
    end
  end

  defp swap_many_in_ets(writes) do
    :global.trans({{__MODULE__, @table}, self()}, fn ->
      if Enum.all?(writes, &matches_expected?/1) do
        :ets.insert(@table, Enum.map(writes, &write_pair/1))
        :ok
      else
        {:error, :conflict}
      end
    end)
  end

  defp write_pair({key, _expected, bytes}), do: {key, bytes}

  defp matches_expected?({key, expected, _bytes}) do
    case :ets.lookup(@table, key) do
      [] -> expected == :not_found
      [{^key, bytes}] -> expected == bytes
    end
  end

  @impl true
  def delete(key, opts) do
    {adapter, inner} = opts[:delegate]

    with :ok <- adapter.delete(key, inner) do
      :ets.delete(opts[:stats], {:record, key})
      count(opts[:stats], family(key), :deletes, 0)
      :ok
    end
  end

  def snapshot({__MODULE__, opts}) do
    :ets.foldl(
      fn
        {{:record, key}, bytes}, acc ->
          add(acc, family(key), %{retained_bytes: bytes, records: 1})

        {{family, :reads}, calls, bytes}, acc ->
          add(acc, family, %{reads: calls, read_bytes: bytes})

        {{family, :writes}, calls, bytes}, acc ->
          add(acc, family, %{writes: calls, write_bytes: bytes})

        {{family, :deletes}, calls, _bytes}, acc ->
          add(acc, family, %{deletes: calls})
      end,
      %{},
      opts[:stats]
    )
  end

  defp count(stats, family, operation, size) do
    key = {family, operation}
    :ets.update_counter(stats, key, [{2, 1}, {3, size}], {key, 0, 0})
  end

  defp record_write(stats, key, bytes) do
    count(stats, family(key), :writes, byte_size(bytes))
    :ets.insert(stats, {{:record, key}, byte_size(bytes)})
  end

  defp add(snapshot, family, values) do
    Map.update(snapshot, family, values, &Map.merge(&1, values, fn _, a, b -> a + b end))
  end

  defp family("jidoka:runtime:session:" <> _), do: :session
  defp family("jido:agent:" <> _), do: :agent
  defp family("jido:execution:" <> _), do: :execution
  defp family(_key), do: :other
end
