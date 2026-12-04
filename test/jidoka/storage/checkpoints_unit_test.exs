defmodule Jidoka.Storage.CheckpointsUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.Storage
  alias Jidoka.Storage.Checkpoints.Record

  @moduletag :unit

  test "commits a batch with both new and token-guarded checkpoints" do
    repo = Storage.repo()
    adapter = Storage.checkpoint_adapter()
    token = <<1, 2, 3>>

    expect(repo, :transact, fn callback -> callback.() end)

    expect(repo, :insert_all, fn source, records, options ->
      send(self(), {:insert, source, records, options})
      {1, nil}
    end)

    expect(repo, :update_all, fn query, options ->
      send(self(), {:update, query, options})
      {1, nil}
    end)

    assert :ok =
             Storage.compare_and_swap_checkpoints(adapter, [
               {"new", :not_found, "one"},
               {"existing", {:token, token}, "two"}
             ])

    assert_received {:insert, Record, [%{key: "new", value: "one", write_token: token_one}],
                     options}

    assert byte_size(token_one) == 16
    assert options[:on_conflict] == :nothing
    assert options[:conflict_target] == [:key]

    assert_received {:update, query, options}
    assert query.from.source == {"jido_persistence_records", Record}
    assert [where] = query.wheres
    assert where.params == [{"existing", {0, :key}}, {token, {0, :write_token}}]
    assert options[:set][:value] == "two"
    assert byte_size(options[:set][:write_token]) == 16
  end

  test "stops the batch at a stale checkpoint and preserves an adapter failure" do
    repo = Storage.repo()
    adapter = Storage.checkpoint_adapter()

    expect(repo, :transact, fn callback -> callback.() end)

    expect(repo, :update_all, fn query, options ->
      send(self(), {:update, query, options})
      {0, nil}
    end)

    reject(repo, :insert_all, 3)

    assert {:error, :conflict} =
             Storage.compare_and_swap_checkpoints(adapter, [
               {"stale", "previous", "candidate"},
               {"next", :not_found, "untouched"}
             ])

    assert_received {:update, query, options}
    assert [where] = query.wheres
    assert where.params == [{"stale", {0, :key}}, {"previous", {0, :value}}]
    assert options[:set][:value] == "candidate"

    expect(repo, :transact, fn _callback -> raise "private driver error" end)

    assert {:error, :checkpoint_transaction_failed} =
             Storage.compare_and_swap_checkpoints(adapter, [{"next", :not_found, "untouched"}])
  end

  test "uses a continuation key only when the next row exists" do
    repo = Storage.repo()
    prefix = "turn:"
    first = {"turn:1", <<1>>}
    second = {"turn:2", <<2>>}
    third = {"turn:3", <<3>>}

    for {cursor, rows, next} <- [
          {nil, [first, second, third], "turn:2"},
          {"turn:2", [third], nil}
        ] do
      expect(repo, :all, fn query ->
        assert [where] = query.wheres
        assert Enum.map(where.params, &elem(&1, 0)) == [cursor || prefix, prefix <> <<255>>]
        assert query.limit.params == [{3, :integer}]
        rows
      end)

      assert {:ok, page, ^next} = Storage.checkpoint_page(prefix, cursor, 2)
      assert page == Enum.take(rows, 2)
    end
  end

  test "returns checkpoint aggregates without loading checkpoint bytes" do
    repo = Storage.repo()
    result = %{count: 2, bytes: 5, largest_bytes: 3}

    expect(repo, :one!, fn query ->
      assert query.from.source == {"jido_persistence_records", Record}
      result
    end)

    assert {:ok, ^result} = Storage.checkpoint_usage()

    expect(repo, :one!, fn _query -> raise DBConnection.ConnectionError, "private details" end)
    assert {:error, :checkpoint_read_failed} = Storage.checkpoint_usage()

    expect(repo, :all, fn _query -> raise DBConnection.ConnectionError, "private details" end)
    assert {:error, :checkpoint_read_failed} = Storage.checkpoint_page("turn:", nil, 2)
  end

  test "exports only checkpoint identity, bytes, and write token in key order" do
    expect(Ash, :read, fn Record, options ->
      assert options[:action] == :ash_jido_persistence_read
      assert options[:authorize?] == false

      {:ok,
       [
         %{key: "z", value: <<0>>, write_token: <<1>>, ignored: "private"},
         %{key: "a", value: <<2>>, write_token: <<3>>, ignored: "private"}
       ]}
    end)

    assert {:ok,
            [
              %{key: "a", value: <<2>>, write_token: <<3>>},
              %{key: "z", value: <<0>>, write_token: <<1>>}
            ]} = Storage.checkpoint_records()

    expect(Ash, :read, fn Record, _options -> {:error, :offline} end)
    assert {:error, :offline} = Storage.checkpoint_records()
  end
end
