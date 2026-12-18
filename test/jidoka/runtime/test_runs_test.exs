defmodule Jidoka.Runtime.TestRunsTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Jido.Agent.Address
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

  test "reserves a run and its Chat index, then publishes the verified result", %{config: config} do
    id = Jido.Id.uuid7()

    records =
      isolate_execution(config, id, fn ids ->
        response(ids, %{status: :completed, output: "Review outcome"})
      end)

    request = %{
      id: id,
      revision: 2,
      input: "Review this.",
      expectation: "outcome",
      room_id: @room
    }

    assert {:ok, %{id: ^id, status: :running, agent_id: @agent, revision: 2}} =
             TestRuns.start(@owner, @agent, request)

    assert_receive {:reserved, index, %{id: ^id, status: :running, owner_id: @owner}}, 1_000
    assert String.starts_with?(index, "jidoka:runtime:chat-tests:v1:" <> @room <> ":")
    assert String.ends_with?(index, ":" <> id)
    assert_receive {:finished, %{id: ^id, status: :succeeded, output: "Review outcome"}}, 1_000
    assert_receive :worker_stopped, 1_000

    assert {:ok, %{status: :succeeded, output: "Review outcome"} = result} =
             TestRuns.start(@owner, @agent, request)

    refute Map.has_key?(result, :owner_id)
    assert :ets.lookup(records, run_key(id)) != []

    assert {:error, :test_request_conflict} =
             TestRuns.start(@owner, @agent, %{request | input: "Different input"})
  end

  test "preserves a valid result that fails its text expectation", %{config: config} do
    id = Jido.Id.uuid7()

    isolate_execution(config, id, fn ids ->
      response(ids, %{status: :completed, output: "No matching items."})
    end)

    request = %{id: id, revision: 2, input: "Review this.", expectation: "at least one"}
    assert {:ok, %{status: :running}} = TestRuns.start(@owner, @agent, request)

    assert_receive {:finished,
                    %{stage: :expectation, status: :failed, output: "No matching items."}},
                   1_000

    assert_receive :worker_stopped, 1_000
  end

  for {category, reason} <- [
        timeout: "The model request timed out.",
        rate_limit: "The provider limited the request rate.",
        unavailable: "The model provider was unavailable.",
        overloaded: "The model provider was overloaded.",
        invalid_provider_reply: "The model request failed. Check the model and provider settings."
      ] do
    @tag category: category, reason: reason
    test "uses a safe public reason for model failure #{category}", %{
      config: config,
      category: category,
      reason: reason
    } do
      id = Jido.Id.uuid7()

      isolate_execution(config, id, fn ids ->
        response(ids, %{
          reason_code: :model,
          model_attempts: [%{outcome: %{category: category, message: "private provider details"}}]
        })
      end)

      assert {:ok, %{status: :running}} =
               TestRuns.start(@owner, @agent, %{id: id, revision: 2, input: "Review this."})

      assert_receive {:finished, %{id: ^id, stage: :inference, status: :failed, reason: ^reason}},
                     1_000

      assert_receive :worker_stopped, 1_000
    end
  end

  for {outcome, stage, status} <- [
        {:limits, :inference, :failed},
        {:empty, :response, :failed},
        {:unavailable, :runtime, :unknown},
        {:mismatched, :runtime, :failed}
      ] do
    @tag outcome: outcome, stage: stage, status: status
    test "records #{outcome} and stops the isolated Agent", %{
      config: config,
      outcome: outcome,
      stage: stage,
      status: status
    } do
      id = Jido.Id.uuid7()

      isolate_execution(config, id, fn ids ->
        case outcome do
          :limits -> response(ids, %{reason_code: :limits})
          :empty -> response(ids, %{status: :completed, output: ""})
          :unavailable -> {:error, :worker_unavailable}
          :mismatched -> response({"different-turn", elem(ids, 1)}, %{output: "Wrong answer"})
        end
      end)

      assert {:ok, %{status: :running}} =
               TestRuns.start(@owner, @agent, %{id: id, revision: 2, input: "Review this."})

      assert_receive {:finished, %{id: ^id, stage: ^stage, status: ^status} = run}, 1_000
      refute Map.has_key?(run, :output)
      assert_receive :worker_stopped, 1_000
    end
  end

  test "retains the original input and expectation when an unknown run is retried", %{
    config: config
  } do
    old = %{fixture() | status: :unknown} |> Map.put(:expectation, "outcome")
    id = Jido.Id.uuid7()

    records =
      isolate_execution(config, id, fn ids ->
        result = response(ids, %{status: :completed, output: "Review outcome"})
        {:ok, turn} = result
        {:ok, %{turn | status: :timed_out}}
      end)

    {:ok, bytes} = Config.encode(config, old)
    :ets.insert(records, {run_key(old.id), bytes})

    assert {:ok, %{status: :running, rerun_of: prior, input: input, expectation: "outcome"}} =
             TestRuns.start(@owner, @agent, %{
               id: id,
               revision: 2,
               rerun_of: old.id,
               room_id: @room
             })

    assert {prior, input} == {old.id, old.input}
    assert_receive {:finished, %{stage: :runtime, status: :unknown}}, 1_000
    assert_receive :worker_stopped, 1_000
  end

  test "rejects a stale definition or a test history that belongs to another Agent", %{
    config: config
  } do
    old = %{fixture() | agent_id: "different-agent", status: :failed}
    stub_read(config, [old])
    reject(&Storage.compare_and_swap_checkpoints/2)
    reject(&Jidoka.Agents.test_profile/1)

    request = %{id: Jido.Id.uuid7(), revision: 2, room_id: @room}

    assert {:error, :test_run_not_found} =
             TestRuns.start(@owner, @agent, Map.put(request, :rerun_of, old.id))

    assert {:error, :test_run_not_found} =
             TestRuns.start(@owner, @agent, Map.put(request, :rerun_of, "invalid"))

    expect(Jidoka.Agents, :get, fn @agent -> {:ok, %{definition_version: 3, document: %{}}} end)

    assert {:error, {:agent_stream_conflict, 3}} =
             TestRuns.start(@owner, @agent, Map.put(request, :input, "Check this."))
  end

  test "distinguishes a broken test record from a missing one and hides it from the room" do
    id = Jido.Id.uuid7()
    key = run_key(id)

    expect(Store, :read, fn @store, ^key -> {:ok, "invalid checkpoint", :present} end)
    expect(Store, :read, fn @store, ^key -> {:error, :not_found} end)
    expect(Store, :read, 2, fn @store, ^key -> {:error, :disk_unavailable} end)

    assert {:error, :test_run_storage_error} = TestRuns.get(@owner, @agent, id)
    assert {:error, :test_run_not_found} = TestRuns.get(@owner, @agent, id)

    assert {:error, :test_run_storage_error} =
             TestRuns.start(@owner, @agent, %{id: id, revision: 2, input: "Check this."})

    assert {:error, :test_run_not_found} = TestRuns.get_chat_test(@owner, @room, id)
    assert {:error, :test_run_not_found} = TestRuns.get_chat_test(@owner, @room, nil)
    assert {:error, :test_run_not_found} = TestRuns.get(@owner, @agent, nil)
  end

  defp isolate_execution(config, id, result) do
    start_supervised!(TestRuns.child_spec())
    caller = self()
    key = run_key(id)
    records = :ets.new(:test_runs, [:public])
    worker = self()

    stub(Store, :read, fn @store, key ->
      case :ets.lookup(records, key) do
        [{^key, bytes}] -> {:ok, bytes, {:token, "saved-version"}}
        [] -> {:error, :not_found}
      end
    end)

    expect(Storage, :compare_and_swap_checkpoints, fn @store, writes ->
      {indexes, [{^key, :not_found, bytes}]} = Enum.split(writes, -1)
      assert {:ok, %{status: :running, id: ^id} = run} = Config.decode(config, bytes)
      :ets.insert(records, {key, bytes})

      case indexes do
        [{index, :not_found, ^id}] -> send(caller, {:reserved, index, run})
        [] -> refute Map.has_key?(run, :room_id)
      end

      :ok
    end)

    expect(Storage, :compare_and_swap_checkpoints, fn @store,
                                                      [{^key, {:token, "saved-version"}, bytes}] ->
      assert {:ok, run} = Config.decode(config, bytes)
      :ets.insert(records, {key, bytes})
      send(caller, {:finished, run})
      :ok
    end)

    expect(Jidoka.Agents, :get, fn @agent ->
      {:ok, %{definition_version: 2, document: %{"id" => @agent}}}
    end)

    expect(Jidoka.Agents, :test_profile, fn %{"id" => @agent} ->
      {:ok, %{model: "openai:gpt-5-mini"}}
    end)

    expect(Jidoka.Agents, :load_definition, fn @agent, 2 ->
      {:ok, Jido.Agent.define!(%{name: "Reviewer"})}
    end)

    expect(Jido, :start_agent, fn Jidoka.Jido, agent, opts ->
      assert "test-run-" <> id = agent.id
      assert Jido.Id.uuid7?(id)
      assert opts == [persistence: false, idle_timeout: 45_000, idle_policy: :stop]
      {:ok, worker}
    end)

    expect(Jido.AgentServer, :await_ready, fn ^worker -> :ok end)

    expect(Jido.AgentServer, :submit, fn ^worker, signal, opts ->
      assert %Jido.Signal{
               type: "jido.ai.request",
               source: "/jidoka/test-run",
               data: %{input: _, stream: false}
             } =
               signal

      assert opts[:turn_id] == signal.id
      assert %{"id" => session_id} = opts[:context].jido_ai_session
      Process.put(:test_run_ids, {signal.id, session_id})
      %Jido.AgentServer.Pending{turn_id: signal.id, request_id: "request"}
    end)

    expect(Jido.AgentServer, :await, fn pending, 30_000 ->
      {id, _session} = ids = Process.get(:test_run_ids)
      assert id == pending.turn_id
      result.(ids)
    end)

    expect(Jido.AgentServer, :cancel_turn, fn ^worker, id ->
      assert Jido.Id.uuid7?(id)
      :ok
    end)

    expect(Jido, :stop_agent, fn Jidoka.Jido, ^worker ->
      send(caller, :worker_stopped)
      :ok
    end)

    records
  end

  defp response({turn, session}, data) do
    data = Map.merge(data, %{request_id: turn, session_id: session})
    signal = Jido.Signal.new!("jido.ai.response", data, source: "/test")
    address = Address.new!(namespace: "jidoka", id: @agent)

    {:ok,
     %Jido.AgentServer.TurnResult{
       turn_id: turn,
       agent_address: address,
       agent_activation_id: "test",
       status: :committed,
       durability: :memory,
       agent_revision: 1,
       persistence_revision: nil,
       reply: signal
     }}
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
