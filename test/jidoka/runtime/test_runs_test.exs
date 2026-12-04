defmodule Jidoka.Runtime.TestRunsTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jido.Persistence.{Config, Store}
  alias Jidoka.Runtime.TestRuns
  alias Jidoka.Storage

  @moduletag :unit
  @store {Jido.Persistence.ETS, []}
  @owner "owner"
  @agent "reviewer"
  @room "room-1"

  setup do
    stub(Storage, :checkpoint_adapter, fn -> @store end)
    {:ok, config} = Config.open(@store)
    %{config: config}
  end

  test "only exposes matching owner, Agent, and room and hides internal ownership", %{
    config: config
  } do
    run = fixture()
    stub_read(config, [run])

    assert {:ok, result} = TestRuns.get(@owner, @agent, run.id)
    assert result == Map.delete(run, :owner_id)
    assert {:ok, ^result} = TestRuns.get_chat_test(@owner, @room, run.id)
    assert {:error, :test_run_not_found} = TestRuns.get("other", @agent, run.id)
    assert {:error, :test_run_not_found} = TestRuns.get(@owner, "other", run.id)
    assert {:error, :test_run_not_found} = TestRuns.get_chat_test(@owner, "other", run.id)
    assert {:error, :test_run_not_found} = TestRuns.get(@owner, @agent, "invalid")
  end

  test "keeps page cursors scoped and omits missing or unauthorized runs", %{config: config} do
    run = fixture()
    other = %{fixture() | owner_id: "other"}
    missing = Jido.Id.uuid7()
    stub_read(config, [run, other])

    prefix = "jidoka:runtime:chat-tests:v1:room-1:"
    cursor = prefix <> "cursor"
    next = prefix <> "next"

    expect(Storage, :checkpoint_page, fn ^prefix, ^cursor, 12 ->
      {:ok, [{"one", run.id}, {"two", other.id}, {"three", missing}], next}
    end)

    assert {:ok, %{tests: [result], next: ^next}} =
             TestRuns.list_chat_tests(@owner, @room, cursor)

    assert result == Map.delete(run, :owner_id)

    assert {:error, :test_run_storage_error} =
             TestRuns.list_chat_tests(@owner, @room, "jidoka:runtime:chat-tests:v1:another:")
  end

  test "treats an expired run as unknown and writes the transition with the previous token", %{
    config: config
  } do
    run = %{fixture() | status: :running, started_at: DateTime.add(DateTime.utc_now(), -60)}
    stub_read(config, [run])
    key = run_key(run.id)

    expect(Storage, :compare_and_swap_checkpoints, fn @store,
                                                      [{^key, {:token, "saved-version"}, bytes}] ->
      assert {:ok, updated} = Config.decode(config, bytes)
      assert updated.input == run.input
      assert updated.status == :unknown
      assert updated.stage == :runtime
      assert %DateTime{} = updated.finished_at
      :ok
    end)

    assert {:ok, %{status: :unknown, stage: :runtime}} = TestRuns.get(@owner, @agent, run.id)
  end

  test "rejects empty, malformed, and oversized requests before reading or writing" do
    reject(Store, :read, 2)
    reject(Storage, :compare_and_swap_checkpoints, 2)
    base = %{id: Jido.Id.uuid7(), revision: 1, input: "Check this."}

    assert {:error, :invalid_test_request} = TestRuns.start(@owner, @agent, %{base | id: "old"})
    assert {:error, :invalid_test_request} = TestRuns.start(@owner, @agent, %{base | revision: 0})
    assert {:error, :invalid_test_input} = TestRuns.start(@owner, @agent, %{base | input: " \n "})

    assert {:error, :invalid_test_input} =
             TestRuns.start(@owner, @agent, %{base | input: <<255>>})

    assert {:error, :invalid_test_expectation} =
             TestRuns.start(
               @owner,
               @agent,
               Map.put(base, :expectation, String.duplicate("x", 1_001))
             )
  end

  test "a failed run requires a newer revision and a successful run cannot be retried", %{
    config: config
  } do
    failed = %{fixture() | status: :failed}
    successful = fixture()
    stub_read(config, [failed, successful])
    reject(Storage, :compare_and_swap_checkpoints, 2)
    base = %{id: Jido.Id.uuid7(), revision: failed.revision, room_id: @room}

    assert {:error, :test_revision_required} =
             TestRuns.start(@owner, @agent, Map.put(base, :rerun_of, failed.id))

    assert {:error, :test_run_not_retryable} =
             TestRuns.start(@owner, @agent, Map.put(base, :rerun_of, successful.id))

    assert {:error, :test_run_not_found} =
             TestRuns.start("other", @agent, Map.put(base, :rerun_of, failed.id))
  end

  defp fixture do
    %{
      id: Jido.Id.uuid7(),
      owner_id: @owner,
      agent_id: @agent,
      room_id: @room,
      revision: 1,
      input: "Check this.",
      status: :succeeded,
      started_at: DateTime.utc_now()
    }
  end

  defp stub_read(config, runs) do
    records = Map.new(runs, fn run -> {run_key(run.id), Config.encode(config, run)} end)

    stub(Store, :read, fn @store, key ->
      case Map.fetch(records, key) do
        {:ok, {:ok, bytes}} -> {:ok, bytes, {:token, "saved-version"}}
        :error -> {:error, :not_found}
      end
    end)
  end

  defp run_key(id), do: "jidoka:runtime:test-run:v1:" <> id
end
