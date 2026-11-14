defmodule Jidoka.AgentsTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Persistence
  alias Jidoka.Agents
  alias Jidoka.Runtime
  alias Jidoka.Agents.{Agent, AgentEvent, DerivedAgent, Lowerer, Store, StoredAgent}
  alias JidokaTest.{AgentDocuments, AshData}

  test "create provisions one inactive durable Agent and returns the final nested view" do
    {_pool, opts} = start_runtime("create")
    document = AgentDocuments.greeter("alice", "Alice")

    assert {:ok, agent} = Agents.create(document, opts)
    assert_agent_shape(agent)

    assert %{
             id: "alice",
             name: "Alice",
             description: _,
             source: :data_defined,
             status: :saved,
             stored: %{
               document: ^document,
               stream_version: 1,
               definition_version: 1,
               definition_status: :ready,
               provisioning_status: :ready,
               enabled: false,
               activation: :lazy
             },
             derived: %{
               contract: %{
                 "type" => "jidoka.agent.contract",
                 "id" => "alice"
               },
               operations: [
                 %{
                   "kind" => "action",
                   "signal_type" => "agent.greet",
                   "target_id" => "actions/greet/v1",
                   "input_schema" => %{"type" => "object"}
                 }
               ]
             },
             runtime: %{materialized: false, running: false, state: nil, error: nil}
           } = agent

    assert %Agent{
             enabled: false,
             stream_version: 1,
             definition_version: 1,
             definition_status: :ready
           } = AshData.agent("alice")

    assert %AgentEvent{event_type: "agent.created", subject_version: 1} =
             AshData.events() |> List.first()

    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, "alice")

    assert {:ok, saved, 0, 0, nil} =
             Persistence.load_agent_address(Jidoka.Jido, address, instance: Jidoka.Jido)

    assert saved.id == "alice"

    assert %{"agents" => 0} = Runtime.status(opts)
    assert :ok = Agents.reconcile(opts)
    assert %{"agents" => 0} = Runtime.status(opts)
  end

  test "create leaves a recoverable pending operation when Runtime is unavailable" do
    id = "saved-without-runtime"
    opts = [jido: :missing_agent_pool, timeout: 10]

    assert {:error,
            {:agent_provisioning_pending,
             %{
               agent: %{
                 id: ^id,
                 status: :pending,
                 stored: %{enabled: false, provisioning_status: :pending}
               },
               reason: {:runtime_unavailable, :pool_not_running},
               stream_version: 1
             }}} = Agents.create(AgentDocuments.greeter(id, "Saved"), opts)

    assert %Agent{id: ^id, enabled: false, stream_version: 1, definition_version: 1} =
             AshData.agent(id)
  end

  test "an exact create retry completes a crash window without a second Agent event" do
    id = "provision-retry"
    {_pool, opts} = start_runtime("provision-retry")
    document = AgentDocuments.greeter(id, "Provision retry")

    failed_opts =
      Keyword.put(opts, :on_step, fn
        :before_agent_provision, ^id -> {:error, :injected_before_agent_provision}
        _step, _agent_id -> :ok
      end)

    assert {:error,
            {:agent_provisioning_pending,
             %{
               agent: %{stored: %{provisioning_status: :pending}},
               reason: :injected_before_agent_provision
             }}} = Agents.create(document, failed_opts)

    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, id)
    assert {:error, :not_found} = Persistence.load_agent_address(Jidoka.Jido, address)

    assert {:ok, %{stored: %{provisioning_status: :ready, stream_version: 1}}} =
             Agents.create(document, opts)

    assert {:ok, %{stored: %{provisioning_status: :ready, stream_version: 1}}} =
             Agents.create(document, opts)

    assert [%AgentEvent{event_type: "agent.created", subject_version: 1}] = AshData.events()
  end

  test "a ready Agent with missing durable state is not silently recreated" do
    id = "lost-durable-state"
    {_pool, opts} = start_runtime("lost-durable-state")
    document = AgentDocuments.greeter(id, "Lost durable state")

    assert {:ok, %{stored: %{provisioning_status: :ready}}} = Agents.create(document, opts)
    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, id)
    assert :ok = Jido.delete_agent(Jidoka.Jido, address)

    assert {:error, {:agent_durable_state_lost, ^id, {:runtime_unavailable, :deleted}}} =
             Agents.create(document, opts)

    assert {:error, :deleted} = Persistence.load_agent_address(Jidoka.Jido, address)
    assert [%AgentEvent{event_type: "agent.created", subject_version: 1}] = AshData.events()
  end

  test "revise replaces one disabled definition and rejects an enabled Agent" do
    id = "revised"
    {_pool, opts} = start_runtime("revised")
    original = AgentDocuments.greeter(id, "Original")
    revised = original |> Map.put("name", "Revised") |> Map.put("description", "New definition")

    assert {:ok, %{stored: %{stream_version: 1, definition_version: 1}}} =
             Agents.create(original, opts)

    assert {:ok,
            %{
              name: "Revised",
              description: "New definition",
              status: :saved,
              stored: %{
                stream_version: 2,
                definition_version: 2,
                enabled: false,
                document: ^revised
              }
            }} = Agents.revise(id, revised, opts)

    assert [
             %AgentEvent{event_type: "agent.created", subject_version: 1},
             %AgentEvent{event_type: "agent.revised", subject_version: 2}
           ] = AshData.events()

    assert {:ok, %{status: :hibernated, stored: %{stream_version: 3, definition_version: 2}}} =
             Agents.enable(id, opts)

    assert {:error, :agent_must_be_disabled} = Agents.revise(id, original, opts)

    assert {:error, {:agent_stream_version_conflict, ^id, 1, 3}} =
             Agents.disable(id, Keyword.put(opts, :expected_stream_version, 1))
  end

  test "definition history and restore create an append-only head and preserve activation" do
    id = "definition-history"
    {_pool, opts} = start_runtime("definition-history")
    original = AgentDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, %{stored: %{stream_version: 1}}} = Agents.create(original, opts)

    assert {:ok, %{stored: %{stream_version: 2, definition_version: 2}}} =
             Agents.revise(id, revised, Keyword.put(opts, :expected_stream_version, 1))

    assert {:ok, %{stored: %{stream_version: 3, activation: :eager}}} =
             Agents.set_activation(id, :eager, Keyword.put(opts, :expected_stream_version, 2))

    assert {:ok,
            [
              %{
                definition_version: 1,
                stream_version: 1,
                document: ^original,
                created_at: %DateTime{}
              },
              %{
                definition_version: 2,
                stream_version: 2,
                document: ^revised,
                created_at: %DateTime{},
                state_policy: :preserve
              }
            ]} = Agents.definition_history(id)

    assert {:ok,
            %{
              stored: %{
                stream_version: 4,
                definition_version: 3,
                activation: :eager,
                document: ^original
              }
            }} =
             Agents.restore(
               id,
               1,
               Keyword.merge(opts, expected_stream_version: 3, state_policy: :preserve)
             )

    assert {:ok, history} = Agents.definition_history(id)

    assert %{
             definition_version: 3,
             stream_version: 4,
             document: ^original,
             state_policy: :preserve,
             restored_from_definition_version: 1
           } = List.last(history)

    assert {:ok, events} = Agents.event_history(id)

    assert Enum.map(events, &{&1.stream_version, &1.event_type}) == [
             {1, "agent.created"},
             {2, "agent.revised"},
             {3, "agent.activation_changed"},
             {4, "agent.revised"}
           ]

    assert Enum.all?(events, &match?(%{occurred_at: %DateTime{}, data: %{}, metadata: %{}}, &1))

    assert {:ok, %{stored: %{stream_version: 4, definition_version: 3}}} =
             Agents.restore(
               id,
               3,
               Keyword.merge(opts, expected_stream_version: 4, state_policy: :reset)
             )

    assert {:error, {:agent_stream_version_conflict, ^id, 3, 4}} =
             Agents.restore(
               id,
               3,
               Keyword.merge(opts, expected_stream_version: 3, state_policy: :preserve)
             )

    assert {:error, {:agent_definition_not_found, ^id, 99}} =
             Agents.restore(
               id,
               99,
               Keyword.merge(opts, expected_stream_version: 4, state_policy: :preserve)
             )

    assert AshData.count(AgentEvent) == 4
  end

  test "reset commits pending first and an exact retry completes without another definition" do
    id = "definition-reset"
    {_pool, opts} = start_runtime("definition-reset")
    original = AgentDocuments.counter(id, "Original", %{"count" => 4})

    revised = AgentDocuments.counter(id, "Reset", %{"count" => 20})

    assert {:ok, %{stored: %{stream_version: 2}}} = Agents.create_and_enable(original, opts)

    assert {:ok, %{"count" => 6}} =
             Agents.call(id, "counter.increment", %{}, opts)

    assert {:ok, %{stored: %{stream_version: 3}}} = Agents.disable(id, opts)

    failed_opts =
      opts
      |> Keyword.put(:expected_stream_version, 3)
      |> Keyword.put(:state_policy, :reset)
      |> Keyword.put(:on_step, fn
        :after_definition_prepare, ^id -> {:error, :injected_after_definition_prepare}
        _step, _agent_id -> :ok
      end)

    assert {:error,
            {:agent_definition_reset_pending,
             %{
               agent: %{
                 stored: %{
                   stream_version: 4,
                   definition_version: 2,
                   definition_status: :reset_pending
                 }
               },
               stream_version: 4,
               reason: :injected_after_definition_prepare
             }}} = Agents.revise(id, revised, failed_opts)

    assert {:error, :agent_definition_pending} = Agents.enable(id, opts)
    assert {:error, :agent_definition_pending} = Agents.set_activation(id, :eager, opts)
    assert {:error, :agent_definition_pending} = Agents.archive(id, opts)

    assert {:error, {:agent_stream_version_required, ^id, 4}} =
             Agents.revise(id, revised, Keyword.put(opts, :state_policy, :reset))

    assert {:error, :agent_definition_reset_conflict} =
             Agents.revise(
               id,
               Map.put(revised, "description", "Different"),
               Keyword.merge(opts, expected_stream_version: 4, state_policy: :reset)
             )

    assert {:ok,
            %{
              stored: %{
                stream_version: 5,
                definition_version: 2,
                definition_status: :ready
              }
            }} =
             Agents.revise(
               id,
               revised,
               Keyword.merge(opts, expected_stream_version: 4, state_policy: :reset)
             )

    assert Enum.map(AshData.events(), & &1.event_type) == [
             "agent.created",
             "agent.enabled",
             "agent.disabled",
             "agent.revised",
             "agent.definition_prepared"
           ]

    assert {:ok, %{stored: %{stream_version: 6}}} = Agents.enable(id, opts)

    assert {:ok, %{"count" => 22}} =
             Agents.call(id, "counter.increment", %{}, opts)

    assert {:ok, ref} = Jido.agent_address(Jidoka.Jido, id)
    assert {:ok, pid} = Jido.resolve_agent(Jidoka.Jido, ref)
    assert is_pid(pid)
  end

  test "historical reset restore clears saved state and retries without duplicate history" do
    id = "historical-reset-restore"
    {_pool, opts} = start_runtime("historical-reset-restore")
    original = AgentDocuments.counter(id, "Original", %{"count" => 4})
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _agent} = Agents.create_and_enable(original, opts)

    assert {:ok, %{"count" => 6}} =
             Agents.call(id, "counter.increment", %{}, opts)

    assert {:ok, %{stored: %{stream_version: 3}}} = Agents.disable(id, opts)

    assert {:ok, %{stored: %{stream_version: 4, definition_version: 2}}} =
             Agents.revise(
               id,
               revised,
               Keyword.merge(opts, expected_stream_version: 3, state_policy: :preserve)
             )

    failed_opts =
      opts
      |> Keyword.put(:expected_stream_version, 4)
      |> Keyword.put(:state_policy, :reset)
      |> Keyword.put(:on_step, fn
        :after_definition_prepare, ^id -> {:error, :injected_after_definition_prepare}
        _step, _agent_id -> :ok
      end)

    assert {:error, {:agent_definition_reset_pending, %{stream_version: 5}}} =
             Agents.restore(id, 1, failed_opts)

    assert {:error, {:agent_stream_version_required, ^id, 5}} =
             Agents.restore(id, 1, Keyword.put(opts, :state_policy, :reset))

    assert {:ok, history} = Agents.definition_history(id)
    assert Enum.map(history, & &1.definition_version) == [1, 2, 3]

    assert %{
             state_policy: :reset,
             restored_from_definition_version: 1
           } = List.last(history)

    assert {:ok,
            %{
              stored: %{
                stream_version: 6,
                definition_version: 3,
                definition_status: :ready,
                document: ^original
              }
            }} =
             Agents.restore(
               id,
               1,
               Keyword.merge(opts, expected_stream_version: 5, state_policy: :reset)
             )

    assert {:ok, history} = Agents.definition_history(id)
    assert Enum.map(history, & &1.definition_version) == [1, 2, 3]

    assert {:ok, %{stored: %{stream_version: 7}}} = Agents.enable(id, opts)

    assert {:ok, %{"count" => 6}} =
             Agents.call(id, "counter.increment", %{}, opts)
  end

  test "migrate policy is rejected before a definition write" do
    id = "unsupported-migrate"
    {_pool, opts} = start_runtime("unsupported-migrate")
    original = AgentDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _agent} = Agents.create(original, opts)

    assert {:error, {:unsupported_agent_state_policy, :migrate}} =
             Agents.revise(id, revised, Keyword.put(opts, :state_policy, :migrate))

    assert AshData.count(AgentEvent) == 1
  end

  test "preserve validation and Runtime failures do not write a definition" do
    id = "preserve-validation"
    {_pool, opts} = start_runtime("preserve-validation")
    original = AgentDocuments.counter(id, "Original", %{"count" => 4})

    candidate = AgentDocuments.greeter(id, "Candidate")

    assert {:ok, _agent} = Agents.create_and_enable(original, opts)

    assert {:ok, %{"count" => 6}} =
             Agents.call(id, "counter.increment", %{}, opts)

    assert {:ok, %{stored: %{stream_version: 3}}} = Agents.disable(id, opts)

    assert {:error, {:runtime_unavailable, :runtime_failure}} =
             Agents.revise(
               id,
               candidate,
               Keyword.merge(opts, expected_stream_version: 3, state_policy: :preserve)
             )

    assert {:ok, %{stored: %{stream_version: 3, definition_version: 1, document: ^original}}} =
             Agents.get(id, opts)

    assert AshData.count(AgentEvent) == 3

    unavailable_id = "preserve-unavailable"

    unavailable_opts = [jido: :missing_agent_pool, timeout: 10]

    unavailable_original = AgentDocuments.greeter(unavailable_id, "Original")
    unavailable_candidate = Map.put(unavailable_original, "name", "Candidate")

    assert {:ok, _agent} = Agents.create(unavailable_original, opts)

    assert {:error, {:runtime_unavailable, :pool_not_running}} =
             Agents.revise(
               unavailable_id,
               unavailable_candidate,
               Keyword.merge(unavailable_opts,
                 expected_stream_version: 1,
                 state_policy: :preserve
               )
             )

    assert %Agent{stream_version: 1, definition_version: 1} = AshData.agent(unavailable_id)
  end

  test "concurrent exact reset retries serialize before checkpoint preparation" do
    task_supervisor = start_supervised!({Task.Supervisor, name: nil})

    id = "concurrent-reset-retry"
    {_pool, opts} = start_runtime("concurrent-reset-retry")
    original = AgentDocuments.counter(id, "Original")
    revised = Map.put(original, "name", "Revised")
    test_process = self()

    assert {:ok, _agent} = Agents.create(original, opts)

    failed_opts =
      opts
      |> Keyword.put(:expected_stream_version, 1)
      |> Keyword.put(:state_policy, :reset)
      |> Keyword.put(:on_step, fn
        :after_definition_prepare, ^id -> {:error, :injected_after_definition_prepare}
        _step, _agent_id -> :ok
      end)

    assert {:error, {:agent_definition_reset_pending, %{stream_version: 2}}} =
             Agents.revise(id, revised, failed_opts)

    retry_opts = Keyword.merge(opts, expected_stream_version: 2, state_policy: :reset)

    first =
      Task.Supervisor.async_nolink(task_supervisor, fn ->
        Agents.revise(
          id,
          revised,
          Keyword.put(retry_opts, :on_step, fn
            :before_definition_prepare, ^id ->
              send(test_process, {:first_retry_preparing, self()})

              receive do
                :continue_first_retry -> :ok
              end

            _step, _agent_id ->
              :ok
          end)
        )
      end)

    assert_receive {:first_retry_preparing, first_pid}, 5_000
    assert first.pid == first_pid

    second =
      Task.Supervisor.async_nolink(task_supervisor, fn ->
        send(test_process, :second_retry_started)

        Agents.revise(
          id,
          revised,
          Keyword.put(retry_opts, :on_step, fn
            :before_definition_prepare, ^id ->
              send(test_process, :second_retry_preparing)
              :ok

            _step, _agent_id ->
              :ok
          end)
        )
      end)

    assert_receive :second_retry_started, 5_000
    assert Task.yield(second, 0) == nil
    refute_received :second_retry_preparing

    send(first.pid, :continue_first_retry)

    assert {:ok,
            %{
              stored: %{
                stream_version: 3,
                definition_version: 2,
                definition_status: :ready
              }
            }} = Task.await(first, 30_000)

    assert {:error, {:agent_stream_version_conflict, ^id, 2, 3}} =
             Task.await(second, 30_000)

    refute_received :second_retry_preparing

    assert Enum.map(AshData.events(), & &1.event_type) == [
             "agent.created",
             "agent.revised",
             "agent.definition_prepared"
           ]
  end

  test "the facade delegates option-bearing definition commands" do
    id = "facade-definition"
    {_pool, opts} = start_runtime("facade-definition")
    original = AgentDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, %{stored: %{stream_version: 1}}} = Jidoka.create_agent(original, opts)

    assert {:ok, %{stored: %{stream_version: 2, activation: :eager}}} =
             Jidoka.set_agent_activation(
               id,
               :eager,
               Keyword.put(opts, :expected_stream_version, 1)
             )

    assert {:ok, %{stored: %{stream_version: 3, definition_version: 2}}} =
             Jidoka.revise_agent(
               id,
               revised,
               Keyword.merge(opts, expected_stream_version: 2, state_policy: :preserve)
             )

    assert {:ok, [%{definition_version: 1}, %{definition_version: 2}]} =
             Jidoka.agent_definition_history(id)

    assert {:ok, %{stored: %{stream_version: 4, definition_version: 3, activation: :eager}}} =
             Jidoka.restore_agent(
               id,
               1,
               Keyword.merge(opts, expected_stream_version: 3, state_policy: :preserve)
             )
  end

  test "disable removes the runtime member and enable restores its checkpoint" do
    id = "disable-enable"
    {_pool, opts} = start_runtime("disable-enable")
    document = AgentDocuments.counter(id, "Counter", %{"count" => 4})

    assert {:ok, %{status: :hibernated}} = Agents.create_and_enable(document, opts)

    assert {:ok, %{"count" => 6}} =
             Agents.call(id, "counter.increment", %{}, opts)

    assert {:ok,
            %{
              status: :saved,
              stored: %{enabled: false, stream_version: 3, definition_version: 1},
              runtime: %{materialized: false, running: false, state: nil, error: nil}
            }} = Agents.disable(id, opts)

    assert {:ok,
            %{
              status: :hibernated,
              stored: %{enabled: true, stream_version: 4, definition_version: 1}
            }} =
             Agents.enable(id, opts)

    assert {:ok, %{"count" => 8}} =
             Agents.call(id, "counter.increment", %{}, opts)

    assert Enum.map(AshData.events(), & &1.event_type) == [
             "agent.created",
             "agent.enabled",
             "agent.disabled",
             "agent.enabled"
           ]
  end

  test "archive removes one disabled projection and keeps its event history" do
    id = "archived"
    {_pool, opts} = start_runtime("archived")
    document = AgentDocuments.greeter(id, "Archived")

    assert {:ok, _agent} = Agents.create(document, opts)
    assert :ok = Agents.archive(id, opts)
    assert :ok = Agents.archive(id, opts)
    assert {:error, :agent_not_found} = Agents.get(id, opts)
    assert {:ok, []} = Agents.list(opts)

    assert Enum.map(AshData.events(), & &1.event_type) == ["agent.created", "agent.archived"]
    assert {:ok, %{agents: 0, events: 2}} = Agents.rebuild_projection()
    assert {:error, :agent_not_found} = Agents.get(id, opts)
  end

  test "archive retries Runtime cleanup without a second event" do
    id = "archive-retry"
    {_pool, opts} = start_runtime("archive-retry")
    document = AgentDocuments.greeter(id, "Archive retry")

    live_agent = enabled_agent(document, :eager)
    assert :ok = Runtime.provision(live_agent, opts)
    assert :ok = Runtime.reconcile([live_agent], opts)
    assert {:ok, %{status: :unavailable}} = Agents.create(document, opts)

    failed_opts =
      Keyword.put(opts, :on_step, fn
        :before_agent_stop, ^id -> {:error, :injected_before_remove}
        _step, _agent_id -> :ok
      end)

    assert {:error, {:agent_archived_but_still_materialized, ^id, :injected_before_remove}} =
             Agents.archive(id, failed_opts)

    assert {:error, :agent_not_found} = Agents.get(id, opts)
    assert %{"agents" => 1} = Runtime.status(opts)

    assert :ok = Agents.archive(id, opts)
    assert %{"agents" => 0} = Runtime.status(opts)

    assert Enum.map(AshData.events(), & &1.event_type) == ["agent.created", "agent.archived"]
  end

  test "enable commits intent, returns pending after failure, and recovers without another event" do
    id = "pending"
    {_pool, opts} = start_runtime("pending")

    assert {:ok, %{status: :saved}} =
             Agents.create(
               AgentDocuments.greeter(id, "Pending"),
               Keyword.put(opts, :activation, :eager)
             )

    failed_opts =
      Keyword.put(opts, :on_step, fn
        :before_agent_start, ^id -> {:error, :injected_before_add}
        _step, _agent_id -> :ok
      end)

    assert {:error, {:agent_enabled_but_not_materialized, ^id, :injected_before_add}} =
             Agents.enable(id, failed_opts)

    assert {:ok,
            %{
              id: ^id,
              status: :hibernated,
              stored: %{enabled: true, stream_version: 2, definition_version: 1},
              runtime: %{materialized: true, running: false, state: nil, error: nil}
            }} = Agents.get(id, opts)

    assert AshData.count(AgentEvent) == 2
    assert :ok = Agents.reconcile(opts)
    assert {:ok, %{status: :running}} = Agents.get(id, opts)
    assert AshData.count(AgentEvent) == 2
  end

  test "opposite lifecycle commands serialize durable intent and Runtime" do
    task_supervisor = start_supervised!({Task.Supervisor, name: nil})

    id = "serialized-lifecycle"
    {_pool, opts} = start_runtime("serialized-lifecycle")
    test_process = self()

    assert {:ok, _agent} =
             Agents.create(
               AgentDocuments.greeter(id, "Serialized"),
               Keyword.put(opts, :activation, :eager)
             )

    enable =
      Task.Supervisor.async_nolink(task_supervisor, fn ->
        Agents.enable(
          id,
          Keyword.put(opts, :on_step, fn
            :before_agent_start, ^id ->
              send(test_process, {:enable_waiting, self()})

              receive do
                :continue_enable -> :ok
              end

            _step, _agent_id ->
              :ok
          end)
        )
      end)

    assert_receive {:enable_waiting, enable_process}, 1_000

    disable =
      Task.Supervisor.async_nolink(task_supervisor, fn ->
        send(test_process, :disable_started)
        Agents.disable(id, opts)
      end)

    assert_receive :disable_started
    assert Task.yield(disable, 0) == nil

    send(enable_process, :continue_enable)
    assert {:ok, %{stored: %{enabled: true}}} = Task.await(enable, 5_000)

    assert {:ok, %{stored: %{enabled: false}, runtime: %{materialized: false}}} =
             Task.await(disable, 5_000)

    assert {:ok, %{stored: %{enabled: false}, runtime: %{materialized: false}}} =
             Agents.get(id, opts)
  end

  test "disable waits for call materialization and a stale call cannot restart the Agent" do
    task_supervisor = start_supervised!({Task.Supervisor, name: nil})

    id = "serialized-call-disable"
    {_pool, opts} = start_runtime("serialized-call-disable")
    test_process = self()

    assert {:ok, %{status: :hibernated}} =
             Agents.create_and_enable(AgentDocuments.counter(id, "Counter"), opts)

    call =
      Task.Supervisor.async_nolink(task_supervisor, fn ->
        Agents.call(
          id,
          "counter.increment",
          %{},
          Keyword.put(opts, :on_step, fn
            :before_agent_materialize, ^id ->
              send(test_process, {:call_materializing, self()})

              receive do
                :continue_call -> :ok
              end

            _step, _agent_id ->
              :ok
          end)
        )
      end)

    assert_receive {:call_materializing, call_process}, 1_000

    disable =
      Task.Supervisor.async_nolink(task_supervisor, fn ->
        send(test_process, :call_disable_started)
        Agents.disable(id, opts)
      end)

    assert_receive :call_disable_started
    assert Task.yield(disable, 0) == nil

    send(call_process, :continue_call)
    _call_result = Task.await(call, 5_000)

    assert {:ok, %{stored: %{enabled: false}, runtime: %{materialized: false}}} =
             Task.await(disable, 5_000)

    assert [] = Jido.list_agents(Jidoka.Jido)
  end

  test "create and enable stops at a recoverable provisioning failure" do
    id = "saved-not-materialized"
    opts = [jido: :missing_agent_pool, timeout: 10]

    assert {:error,
            {:agent_provisioning_pending, %{reason: {:runtime_unavailable, :pool_not_running}}}} =
             Agents.create_and_enable(AgentDocuments.greeter(id, "Saved"), opts)

    assert %Agent{id: ^id, enabled: false, stream_version: 1, definition_version: 1} =
             AshData.agent(id)

    assert AshData.count(AgentEvent) == 1
  end

  test "dormant and running statuses use fresh Runtime observations" do
    {_pool, opts} = start_runtime("statuses")

    assert {:ok, %{id: "lazy", status: :hibernated, runtime: %{running: false}}} =
             Agents.create_and_enable(AgentDocuments.greeter("lazy", "Lazy"), opts)

    eager_opts = Keyword.put(opts, :activation, :eager)

    assert {:ok,
            %{
              id: "eager",
              status: :running,
              stored: %{enabled: true, activation: :eager},
              runtime: %{materialized: true, running: true, state: %{"greetings" => 0}}
            }} = Agents.create_and_enable(AgentDocuments.greeter("eager", "Eager"), eager_opts)

    assert {:ok, agents} = Agents.list(opts)
    assert Enum.map(agents, &{&1.id, &1.status}) == [{"eager", :running}, {"lazy", :hibernated}]
  end

  test "a disabled Agent with a live pool registration is unavailable" do
    {_pool, opts} = start_runtime("disabled-member")
    document = AgentDocuments.greeter("alice", "Alice")

    live_agent = enabled_agent(document, :eager)
    assert :ok = Runtime.provision(live_agent, opts)
    assert :ok = Runtime.reconcile([live_agent], opts)

    assert {:ok,
            %{
              status: :unavailable,
              stored: %{enabled: false},
              runtime: %{
                materialized: true,
                error: %{"code" => "agent_disabled_member"}
              }
            }} = Agents.create(document, opts)
  end

  test "a nonmatching durable record keeps provisioning pending" do
    id = "conflict"
    {_pool, opts} = start_runtime("conflict")
    current = AgentDocuments.greeter(id, "Current")

    stale =
      current
      |> Map.put("description", "Stale")
      |> put_in(["definition", "definition", "description"], "Stale")

    stale_agent = enabled_agent(stale, :eager)
    assert :ok = Runtime.provision(stale_agent, opts)
    assert :ok = Runtime.reconcile([stale_agent], opts)

    assert {:error,
            {:agent_provisioning_pending,
             %{
               agent: %{
                 status: :pending,
                 stored: %{enabled: false, provisioning_status: :pending}
               },
               reason: {:agent_definition_conflict, ^id}
             }}} = Agents.create(current, opts)

    assert {:error, :agent_provisioning_pending} = Agents.enable(id, opts)

    assert {:ok,
            %{
              status: :pending,
              stored: %{enabled: false, provisioning_status: :pending},
              runtime: %{error: %{"code" => "agent_definition_conflict"}}
            }} = Agents.get(id, opts)
  end

  test "a call starts an enabled Agent after an earlier pool failure" do
    id = "pending-call"
    {_pool, opts} = start_runtime("pending-call")

    missing_opts = [jido: :missing_agent_pool, timeout: 10]

    assert {:ok, _agent} = Agents.create(AgentDocuments.greeter(id, "Pending"), opts)

    assert {:error, {:agent_enabled_but_not_materialized, ^id, _reason}} =
             Agents.enable(id, missing_opts)

    assert {:ok, %{"greetings" => 1}} =
             Agents.call(id, "agent.greet", %{"message" => "Hello"}, opts)

    assert %{"agents" => 1} = Runtime.status(opts)
  end

  test "calls fail closed while definition preparation is pending" do
    id = "definition-pending-call"
    {_pool, opts} = start_runtime("definition-pending-call")
    original = AgentDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _agent} = Agents.create(original, opts)
    assert {:ok, lowered} = Lowerer.lower(revised)

    assert {:ok, %StoredAgent{definition_status: :reset_pending}} =
             Store.revise(lowered, state_policy: :reset)

    assert {:ok, %{stored: %{definition_status: :reset_pending}}} = Agents.get(id, opts)

    assert {:error, :agent_definition_pending} =
             Agents.call(id, "agent.greet", %{"message" => "Hello"}, opts)
  end

  test "a lazy call restores its checkpoint and stored initial state does not change" do
    {_pool, opts} = start_runtime("checkpoint")
    document = AgentDocuments.counter("counter", "Counter", %{"count" => 4})

    assert {:ok, %{status: :hibernated}} = Agents.create_and_enable(document, opts)

    assert {:ok, %{"count" => 6}} =
             Agents.call("counter", "counter.increment", %{}, opts)

    assert {:ok, %{runtime: %{state: %{"count" => 6}}}} = Agents.get("counter", opts)
    assert {:ok, [%{id: "counter", runtime: %{state: %{"count" => 6}}}]} = Agents.list(opts)
    assert AshData.agent("counter").initial_state["data"]["count"] == 4

    assert {:ok, %{status: :hibernated}} = Agents.hibernate("counter", opts)
    assert :ok = Agents.reconcile(opts)
    assert {:ok, %{status: :hibernated}} = Agents.get("counter", opts)

    assert {:ok, %{"count" => 8}} =
             Agents.call("counter", "counter.increment", %{}, opts)

    assert {:ok, %{runtime: %{state: %{"count" => 8}}}} = Agents.get("counter", opts)
    assert AshData.agent("counter").initial_state["data"]["count"] == 4
  end

  test "list and get return unavailable views when the selected pool is unavailable" do
    {_pool, opts} = start_runtime("runtime-exit")

    assert {:ok, _agent} =
             Agents.create_and_enable(AgentDocuments.greeter("alice", "Alice"), opts)

    unavailable_opts = [jido: :missing_agent_pool, timeout: 10]

    assert {:ok, %{status: :unavailable, runtime: %{error: %{"code" => "runtime_unavailable"}}}} =
             Agents.get("alice", unavailable_opts)

    assert {:ok,
            [
              %{
                id: "alice",
                status: :unavailable,
                runtime: %{error: %{"code" => "runtime_unavailable"}}
              }
            ]} =
             Agents.list(unavailable_opts)
  end

  test "invalid definitions do not write a row or change Runtime" do
    {_pool, opts} = start_runtime("invalid")

    document =
      "unsafe"
      |> AgentDocuments.greeter("Unsafe")
      |> put_in(
        [
          "definition",
          "definition",
          "routes",
          Access.at(0),
          "handler",
          "target",
          "id"
        ],
        "jidoka/actions/missing"
      )

    assert {:error, _reason} = Agents.create(document, opts)
    refute AshData.agent("unsafe")
    assert AshData.count(AgentEvent) == 0
    assert %{"agents" => 0} = Runtime.status(opts)
  end

  test "the facade keeps only final names and delegates status directly to Runtime" do
    Code.ensure_loaded!(Jidoka)

    assert function_exported?(Jidoka, :create_agent, 1)
    assert function_exported?(Jidoka, :create_and_enable_agent, 1)
    assert function_exported?(Jidoka, :revise_agent, 2)
    assert function_exported?(Jidoka, :revise_agent, 3)
    assert function_exported?(Jidoka, :agent_definition_history, 1)
    assert function_exported?(Jidoka, :agent_event_history, 1)
    assert function_exported?(Jidoka, :restore_agent, 2)
    assert function_exported?(Jidoka, :restore_agent, 3)
    assert function_exported?(Jidoka, :set_agent_activation, 2)
    assert function_exported?(Jidoka, :set_agent_activation, 3)
    assert function_exported?(Jidoka, :enable_agent, 1)
    assert function_exported?(Jidoka, :enable_agent, 2)
    assert function_exported?(Jidoka, :disable_agent, 1)
    assert function_exported?(Jidoka, :disable_agent, 2)
    assert function_exported?(Jidoka, :hibernate_agent, 1)
    assert function_exported?(Jidoka, :hibernate_agent, 2)
    assert function_exported?(Jidoka, :thaw_agent, 1)
    assert function_exported?(Jidoka, :thaw_agent, 2)
    assert function_exported?(Jidoka, :archive_agent, 1)
    assert function_exported?(Jidoka, :archive_agent, 2)
    assert function_exported?(Jidoka, :delete_agent, 1)
    assert function_exported?(Jidoka, :delete_agent, 2)
    assert function_exported?(Jidoka, :get_agent_deletion, 1)
    assert function_exported?(Jidoka, :list_agents, 0)
    assert function_exported?(Jidoka, :get_agent, 1)
    assert function_exported?(Jidoka, :rebuild_agent_projection, 0)
    assert function_exported?(Jidoka, :actions, 0)
    assert function_exported?(Jidoka, :test_action, 3)
    assert function_exported?(Jidoka, :system_health, 0)
    assert function_exported?(Jidoka, :call, 4)
    assert function_exported?(Jidoka, :agent_runtime_status, 1)
    assert function_exported?(Jidoka, :submit_agent_operation, 3)
    assert function_exported?(Jidoka, :get_agent_operation, 1)
    assert function_exported?(Jidoka, :cancel_agent_operation, 1)
    assert function_exported?(Jidoka, :acknowledge_agent_operation, 1)
    assert function_exported?(Jidoka, :status, 0)
    assert %{"agents" => agents} = status = Jidoka.status()
    assert is_integer(agents)
    refute Map.has_key?(status, :agents)
    assert status == Runtime.status([])
  end

  test "the facade default lifecycle and rebuild APIs keep stable errors" do
    assert {:error, :agent_not_found} = Jidoka.hibernate_agent("missing")
    assert {:error, :agent_not_found} = Jidoka.thaw_agent("missing")
    assert {:error, :agent_not_found} = Jidoka.archive_agent("missing")
    assert {:error, :agent_not_found} = Jidoka.delete_agent("missing")
    assert {:error, :agent_deletion_not_found} = Jidoka.get_agent_deletion("missing")
    assert {:error, :agent_not_found} = Jidoka.agent_runtime_status("missing")
    assert {:error, :agent_operation_not_found} = Jidoka.get_agent_operation("missing")
    assert {:error, :session_not_found} = Jidoka.send_message("missing", "Hello")
    assert {:ok, %{agents: 0, events: 0}} = Jidoka.rebuild_agent_projection()
  end

  test "external Agent IDs stay validated strings" do
    assert {:error, %Jido.Error.ValidationError{}} =
             Agents.create(AgentDocuments.greeter("Not Valid", "Unsafe"), jido: Jidoka.Jido)
  end

  defp start_runtime(label) do
    :ok = Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Runtime.reconcile([])
    end)

    {label, [jido: Jidoka.Jido]}
  end

  defp enabled_agent(document, activation) do
    {:ok, lowered} = Lowerer.lower(document, activation: activation)
    stored = StoredAgent.from_document(lowered.document, activation, DateTime.utc_now())
    {:ok, derived} = Lowerer.lower(%{stored | enabled: true})
    {:ok, runtime_input} = DerivedAgent.runtime_input(derived)
    runtime_input
  end

  defp assert_agent_shape(agent) do
    assert Enum.sort(Map.keys(agent)) ==
             Enum.sort([:id, :name, :description, :source, :status, :stored, :derived, :runtime])

    assert Enum.sort(Map.keys(agent.stored)) == [
             :activation,
             :definition_status,
             :definition_version,
             :document,
             :enabled,
             :provisioning_status,
             :stream_version
           ]

    assert Enum.sort(Map.keys(agent.derived)) == [:contract, :operations]

    assert Enum.sort(Map.keys(agent.runtime)) == [
             :error,
             :lifecycle,
             :materialized,
             :running,
             :state
           ]
  end
end
