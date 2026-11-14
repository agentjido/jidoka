defmodule Jidoka.Agents.SchedulesTest do
  use Jidoka.StorageCase, async: false

  import Mimic

  alias Jido.Signal
  alias Jidoka.Agents
  alias Jidoka.Agents.{ScheduleCoordinator, ScheduleDispatcher, Schedules}
  alias Jidoka.Runs
  alias Jidoka.Runtime
  alias JidokaTest.AgentDocuments

  @sql_placeholder (case Application.compile_env!(:jidoka, :storage).target do
                      :server -> "$1"
                      :desktop -> "?"
                    end)

  setup :set_mimic_global
  setup :verify_on_exit!

  setup do
    :ok = Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Runtime.reconcile([])
    end)

    :ok
  end

  test "a due schedule thaws the same durable Agent with its saved state" do
    id = unique_id("scheduled-thaw")
    document = AgentDocuments.scheduler_counter(id, "Scheduled", %{"count" => 4})

    assert {:ok, _agent} = Agents.create_and_enable(document)

    assert {:ok, %{"count" => 6}} =
             Agents.call(id, "counter.increment", %{})

    assert {:ok, _agent} = arm_schedule(id, 1, 3)
    due_at = due_at(id, 1)
    scheduled = await_schedule(id, 1)
    assert {:ok, _signal, delivery_key} = ScheduleDispatcher.occurrence_signal(scheduled)

    assert scheduled.delivery_status == :active

    assert {:error, :background_run_not_found} =
             Runs.find(id, Runs.timer_idempotency_key(delivery_key))

    assert {:ok, stable_ref} = Jido.agent_address(Jidoka.Jido, id)
    assert {:ok, %{status: :hibernated}} = Agents.hibernate(id)
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, stable_ref)

    assert {:ok, %{delivered: 1}} =
             ScheduleCoordinator.run_once(ScheduleCoordinator, now: due_at)

    assert {:ok, ^stable_ref} = Jido.agent_address(Jidoka.Jido, id)
    assert {:ok, _pid} = Jido.resolve_agent(Jidoka.Jido, stable_ref)

    assert {:ok, %{runtime: %{state: %{"count" => 9}}}} = Agents.get(id)

    assert {:ok, %{state: :completed, workflow_kind: :timer_delivery} = run} =
             Runs.find(id, Runs.timer_idempotency_key(delivery_key))

    assert run.outcome["delivery_key"] == delivery_key
    assert run.outcome["timer_kind"] == "cron"
  end

  test "a running Agent receives a scheduled Signal without process replacement" do
    id = unique_id("scheduled-running")
    document = AgentDocuments.scheduler_counter(id, "Running")
    assert {:ok, _agent} = Agents.create_and_enable(document)
    assert {:ok, _result} = Agents.call(id, "counter.increment", %{"amount" => 1})
    assert {:ok, _agent} = arm_schedule(id, 2, 4)
    due_at = due_at(id, 2)
    assert {:ok, ref} = Jido.agent_address(Jidoka.Jido, id)
    assert {:ok, before_pid} = Jido.resolve_agent(Jidoka.Jido, ref)

    assert {:ok, %{delivered: 1}} =
             ScheduleCoordinator.run_once(ScheduleCoordinator, now: due_at)

    assert {:ok, ^before_pid} = Jido.resolve_agent(Jidoka.Jido, ref)
    assert {:ok, %{runtime: %{state: %{"count" => 5}}}} = Agents.get(id)
  end

  test "hibernate and thaw do not change durable schedules" do
    id = unique_id("schedule-lifecycle")

    assert {:ok, _agent} =
             Agents.create_and_enable(AgentDocuments.scheduler_counter(id, "Lifecycle"))

    assert {:ok, _agent} = arm_schedule(id, 11, 3)
    before = await_schedule(id, 11)

    assert {:ok, _agent} = Agents.hibernate(id)
    assert {:ok, _agent} = Agents.thaw(id)
    assert {:ok, [after_thaw]} = Schedules.list(id)

    keys = [:id, :generation, :signal, :next_occurrence_at, :attempt_count]
    assert Map.take(after_thaw, keys) == Map.take(before, keys)
  end

  test "coordinator restart preserves due work" do
    id = unique_id("coordinator-restart")
    document = AgentDocuments.scheduler_counter(id, "Restart")
    assert {:ok, _agent} = Agents.create_and_enable(document)
    assert {:ok, _agent} = arm_schedule(id, 3, 2)
    due_at = due_at(id, 3)
    assert {:ok, _agent} = Agents.hibernate(id)

    name = {:global, {:schedule_coordinator, make_ref()}}

    child =
      Supervisor.child_spec(
        {ScheduleCoordinator, coordinator_options(name: name, enabled: false)},
        id: {:schedule_coordinator, make_ref()}
      )

    start_supervised!(child)
    assert :ok = stop_supervised(child.id)
    start_supervised!(child)

    assert {:ok, %{delivered: 1}} = ScheduleCoordinator.run_once(name, now: due_at)
    assert {:ok, []} = Schedules.due(due_at, 10)
  end

  test "coordinator becomes idle without schedules and can be woken" do
    name = {:global, {:schedule_coordinator, make_ref()}}

    child =
      Supervisor.child_spec(
        {ScheduleCoordinator,
         coordinator_options(name: name, enabled: true, poll_interval: 60_000)},
        id: {:schedule_coordinator, make_ref()}
      )

    pid = start_supervised!(child)
    state = :sys.get_state(name)
    send(pid, {:poll, state.poll_ref})

    idle = :sys.get_state(name)
    assert idle.poll_ref == nil
    assert idle.timer_ref == nil
    assert {:ok, false} = Schedules.any?()

    agent_id = unique_id("wake-schedule")

    context = %{
      agent_id: agent_id,
      jido: Jidoka.Jido,
      partition: nil,
      scope: {Jidoka.Jido, agent_id, nil},
      state_version: 0,
      turn_id: "wake-turn"
    }

    signal = Signal.new!("counter.increment", %{}, source: "/tests/scheduler")
    assert :ok = Schedules.schedule_once(context, 60_000, signal)
    assert {:ok, true} = Schedules.any?()
    assert :ok = ScheduleCoordinator.wake(name)

    awake = :sys.get_state(name)
    assert is_reference(awake.poll_ref)
    assert is_reference(awake.timer_ref)
  end

  test "coordinator stays responsive while a supervised worker delivers" do
    id = unique_id("responsive-coordinator")
    document = AgentDocuments.scheduler_counter(id, "Responsive")
    assert {:ok, _agent} = Agents.create_and_enable(document)
    assert {:ok, _agent} = arm_schedule(id, 12, 2)
    due_at = due_at(id, 12)
    assert {:ok, _agent} = Agents.hibernate(id)

    name = {:global, {:schedule_coordinator, make_ref()}}
    test_process = self()

    start_run = fn delivery, opts ->
      send(test_process, {:schedule_worker_waiting, self()})

      receive do
        :continue_schedule_worker -> Runs.start_timer_delivery(delivery, opts)
      end
    end

    start_supervised!(
      Supervisor.child_spec(
        {ScheduleCoordinator,
         coordinator_options(name: name, enabled: false, start_run: start_run)},
        id: {:schedule_coordinator, make_ref()}
      )
    )

    caller =
      Task.Supervisor.async_nolink(Jidoka.Agents.ScheduleTaskSupervisor, fn ->
        ScheduleCoordinator.run_once(name, now: due_at)
      end)

    assert_receive {:schedule_worker_waiting, worker}

    state = :sys.get_state(name)
    assert map_size(state.in_flight) == 1
    assert map_size(state.batches) == 1

    send(worker, :continue_schedule_worker)
    assert {:ok, %{delivered: 1, failed: 0}} = Task.await(caller, 5_000)
  end

  test "coordinator bounds all active work and keeps one pending wake" do
    id = unique_id("bounded-coordinator")
    assert {:ok, _agent} = Agents.create_and_enable(AgentDocuments.greeter(id, "Bounded"))

    :ok = :sys.suspend(ScheduleCoordinator)
    on_exit(fn -> :sys.resume(ScheduleCoordinator) end)

    current_time = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    context = %{agent_id: id, scope: {Jidoka.Jido, id, nil}, turn_id: "bounded"}

    for message <- ["first", "second"] do
      signal = Signal.new!("agent.greet", %{"message" => message}, source: "/tests/bounded")
      assert :ok = Schedules.schedule_once(context, 0, signal, now: current_time)
    end

    name = {:global, {:schedule_coordinator, make_ref()}}
    test_process = self()
    gate = start_supervised!({Agent, fn -> :block end}, id: make_ref())

    start_run = fn delivery, opts ->
      block? =
        Agent.get_and_update(gate, fn
          :block -> {true, :pass}
          :pass -> {false, :pass}
        end)

      if block? do
        send(test_process, {:bounded_worker_waiting, self()})

        receive do
          :continue_bounded_worker -> :ok
        end
      end

      Runs.start_timer_delivery(delivery, opts)
    end

    start_supervised!(
      Supervisor.child_spec(
        {ScheduleCoordinator,
         coordinator_options(
           name: name,
           enabled: false,
           poll_interval: 60_000,
           batch_size: 1,
           start_run: start_run
         )},
        id: {:schedule_coordinator, make_ref()}
      )
    )

    :sys.replace_state(name, &%{&1 | enabled: true})

    handler = {__MODULE__, self(), make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:jidoka, :agents, :schedule, :dispatch],
        fn _event, _measurements, metadata, pid ->
          send(pid, {:schedule_dispatch, handler, metadata.result})
        end,
        test_process
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    caller =
      Task.Supervisor.async_nolink(Jidoka.Agents.ScheduleTaskSupervisor, fn ->
        ScheduleCoordinator.run_once(name, now: current_time)
      end)

    assert_receive {:bounded_worker_waiting, worker}, 2_000
    on_exit(fn -> send(worker, :continue_bounded_worker) end)
    assert %{in_flight: in_flight, batches: batches} = :sys.get_state(name)
    assert map_size(in_flight) == 1
    assert map_size(batches) == 1

    assert {:error, :schedule_poll_in_progress} =
             ScheduleCoordinator.run_once(name, now: current_time)

    assert :ok = ScheduleCoordinator.wake(name)
    assert %{poll_pending: true} = :sys.get_state(name)
    send(worker, :continue_bounded_worker)

    assert {:ok, %{delivered: 1}} = Task.await(caller, 5_000)
    assert_receive {:schedule_dispatch, ^handler, :delivered}, 5_000
    assert_receive {:schedule_dispatch, ^handler, :delivered}, 5_000
    assert %{in_flight: in_flight, batches: batches, poll_pending: false} = :sys.get_state(name)
    assert in_flight == %{}
    assert batches == %{}
    assert {:ok, []} = Schedules.list(id)
  end

  test "coordinator rejects invalid request and startup options without a process crash" do
    name = {:global, {:schedule_coordinator, make_ref()}}

    pid =
      start_supervised!(
        Supervisor.child_spec(
          {ScheduleCoordinator, coordinator_options(name: name, enabled: false)},
          id: {:schedule_coordinator, make_ref()}
        )
      )

    assert {:error, :invalid_schedule_poll_options} = ScheduleCoordinator.run_once(name, :invalid)

    assert {:error, :invalid_schedule_poll_options} =
             ScheduleCoordinator.run_once(name, now: :invalid)

    assert {:error, :invalid_schedule_poll_options} =
             ScheduleCoordinator.run_once(name, context: %URI{})

    assert {:error, :invalid_schedule_poll_options} =
             ScheduleCoordinator.run_once(name, unknown: true)

    assert {:error, :invalid_schedule_poll_options} =
             ScheduleCoordinator.run_once(name, timeout: :infinity)

    assert Process.alive?(pid)

    assert {:error, :invalid_schedule_coordinator_config} =
             ScheduleCoordinator.start_link(name: nil, enabled: false)

    assert {:error, :invalid_schedule_coordinator_config} =
             ScheduleCoordinator.start_link(name: nil, enabled: :invalid)

    assert {:error, :invalid_schedule_coordinator_config} =
             ScheduleCoordinator.start_link(name: nil, poll_interval: 0)

    assert {:error, :invalid_schedule_coordinator_config} =
             ScheduleCoordinator.start_link(name: nil, unknown: true)

    assert Process.alive?(pid)
  end

  test "automatic poll retries after a schedule storage error" do
    test_process = self()

    expect(Schedules, :due, fn _current_time, _limit ->
      send(test_process, {:automatic_due_storage_error, self()})
      {:error, :schedule_storage_error}
    end)

    name = {:global, {:schedule_coordinator, make_ref()}}

    pid =
      start_supervised!(
        Supervisor.child_spec(
          {ScheduleCoordinator,
           coordinator_options(name: name, enabled: true, poll_interval: 60_000)},
          id: {:schedule_coordinator, make_ref()}
        )
      )

    assert_receive {:automatic_due_storage_error, ^pid}, 2_000

    assert %{
             poll_ref: poll_ref,
             timer_ref: timer_ref,
             in_flight: %{},
             batches: %{}
           } = :sys.get_state(name)

    assert Process.alive?(pid)
    assert is_reference(poll_ref)
    assert is_reference(timer_ref)
    assert is_integer(Process.read_timer(timer_ref))
  end

  test "coordinator retries a lease when its supervised worker exits" do
    id = unique_id("exiting-schedule-worker")
    document = AgentDocuments.scheduler_counter(id, "Exiting worker")
    assert {:ok, _agent} = Agents.create_and_enable(document)
    assert {:ok, _agent} = arm_schedule(id, 15, 2)
    due_at = due_at(id, 15)
    assert {:ok, _agent} = Agents.hibernate(id)

    name = {:global, {:schedule_coordinator, make_ref()}}
    test_process = self()

    start_run = fn delivery, opts ->
      send(test_process, {:schedule_worker_blocked, self()})

      receive do
        :continue_schedule_worker -> Runs.start_timer_delivery(delivery, opts)
      end
    end

    start_supervised!(
      Supervisor.child_spec(
        {ScheduleCoordinator,
         coordinator_options(name: name, enabled: false, start_run: start_run)},
        id: {:schedule_coordinator, make_ref()}
      )
    )

    caller =
      Task.Supervisor.async_nolink(Jidoka.Agents.ScheduleTaskSupervisor, fn ->
        ScheduleCoordinator.run_once(name, now: due_at)
      end)

    assert_receive {:schedule_worker_blocked, worker}
    assert [%{pid: ^worker}] = name |> :sys.get_state() |> Map.fetch!(:in_flight) |> Map.values()

    Process.exit(worker, :kill)

    assert {:ok, %{failed: 1, delivered: 0}} = Task.await(caller, 5_000)
    assert :sys.get_state(name).in_flight == %{}
    assert {:ok, [retried]} = Schedules.list(id)
    assert retried.attempt_count == 1
    assert retried.last_failure_code == "schedule_worker_exit"
    assert DateTime.compare(retried.next_occurrence_at, due_at) == :gt
  end

  test "failed work backs off, stops, and supports an explicit retry" do
    id = unique_id("schedule-retry-policy")
    assert {:ok, _agent} = Agents.create(AgentDocuments.greeter(id, "Retry policy"))

    current_time = ~U[2026-10-31 12:00:00.000000Z]

    context = %{
      agent_id: id,
      scope: {Jidoka.Jido, id, nil},
      turn_id: "retry-turn"
    }

    signal = Signal.new!("agent.greet", %{"message" => "Retry"}, source: "/tests/retry")
    assert :ok = Schedules.schedule_once(context, 0, signal, now: current_time)
    assert {:ok, [due]} = Schedules.due(current_time, 1)

    assert {:ok, first} = Schedules.lease(due.id, "first", now: current_time)

    assert :ok =
             Schedules.fail(first, :first_failure,
               now: current_time,
               retry_base_ms: 10,
               retry_max_ms: 100,
               max_attempts: 2
             )

    retry_at = DateTime.add(current_time, 10, :millisecond)
    assert {:ok, []} = Schedules.due(current_time, 1)
    assert {:ok, [retry]} = Schedules.due(retry_at, 1)
    assert retry.attempt_count == 1
    assert retry.delivery_status == :active
    assert retry.last_failure_code == "first_failure"
    assert retry.last_failed_at == current_time

    assert {:ok, second} = Schedules.lease(retry.id, "second", now: retry_at)

    assert :ok =
             Schedules.fail(second, :second_failure,
               now: retry_at,
               retry_base_ms: 10,
               retry_max_ms: 100,
               max_attempts: 2
             )

    assert {:ok, [terminal]} = Schedules.list(id)
    assert terminal.next_occurrence_at == nil
    assert terminal.attempt_count == 2
    assert terminal.delivery_status == :failed
    assert terminal.last_failure_code == "second_failure"
    assert terminal.last_failed_at == retry_at
    assert {:ok, false} = Schedules.pollable?()
    assert {:ok, true} = Schedules.any?()

    manual_retry_at = DateTime.add(retry_at, 1, :second)
    assert :ok = Schedules.retry_failed(terminal.id, now: manual_retry_at)
    assert {:ok, [retried]} = Schedules.due(manual_retry_at, 1)
    assert retried.attempt_count == 0
    assert retried.delivery_status == :active
    assert retried.last_failure_code == nil
    assert retried.last_failed_at == nil
  end

  test "a worker failure retries the lease and does not crash the coordinator" do
    id = unique_id("schedule-worker-failure")
    assert {:ok, _agent} = Agents.create_and_enable(AgentDocuments.scheduler_counter(id, "Crash"))
    assert {:ok, _agent} = arm_schedule(id, 13, 2)
    due_at = due_at(id, 13)
    assert {:ok, _agent} = Agents.hibernate(id)

    name = {:global, {:schedule_coordinator, make_ref()}}

    start_run = fn _delivery, _opts -> {:error, :runtime_unavailable} end

    start_supervised!(
      Supervisor.child_spec(
        {ScheduleCoordinator,
         coordinator_options(name: name, enabled: false, start_run: start_run)},
        id: {:schedule_coordinator, make_ref()}
      )
    )

    assert {:ok, %{failed: 1, delivered: 0}} =
             ScheduleCoordinator.run_once(name, now: due_at)

    assert :sys.get_state(name).in_flight == %{}
    assert {:ok, [retried]} = Schedules.list(id)
    assert retried.attempt_count == 1
    assert retried.last_failure_code == "runtime_unavailable"
    assert DateTime.compare(retried.next_occurrence_at, due_at) == :gt
  end

  test "callback retry after Jido restart returns one completed Timer run" do
    id = unique_id("lease-retry")

    assert {:ok, _agent} =
             Agents.create_and_enable(AgentDocuments.scheduler_counter(id, "Lease"))

    assert {:ok, _agent} = arm_schedule(id, 4, 2)
    current_time = due_at(id, 4)
    assert {:ok, [schedule]} = Schedules.due(current_time, 10)

    assert {:ok, first} =
             Schedules.lease(schedule.id, "first", now: current_time, lease_ms: 1_000)

    assert {:ok, first_signal, first_occurrence_id} =
             ScheduleDispatcher.occurrence_signal(first)

    delivery = timer_delivery(first, first_signal, first_occurrence_id)

    assert {:ok, %{id: run_id, state: :completed}} =
             Runs.start_timer_delivery(delivery,
               now: DateTime.to_unix(current_time, :millisecond)
             )

    assert {:ok, %{runtime: %{state: %{"count" => 2}}}} = Agents.get(id)

    on_exit(fn ->
      unless Process.whereis(Jidoka.Jido) do
        _ = Supervisor.restart_child(Jidoka.Supervisor, Jidoka.Jido)
      end
    end)

    assert :ok = Supervisor.terminate_child(Jidoka.Supervisor, Jidoka.Jido)
    assert {:ok, _pid} = Supervisor.restart_child(Jidoka.Supervisor, Jidoka.Jido)

    retry_time = DateTime.add(current_time, 2, :second)

    assert {:ok, second} =
             Schedules.lease(schedule.id, "second", now: retry_time, lease_ms: 1_000)

    assert first.lease_id != second.lease_id

    assert {:ok, _second_signal, second_occurrence_id} =
             ScheduleDispatcher.occurrence_signal(second)

    assert second_occurrence_id == first_occurrence_id

    assert {:ok, :delivered} =
             ScheduleDispatcher.dispatch(second,
               now: retry_time,
               start_run: &Runs.start_timer_delivery/2
             )

    assert {:ok, %{id: ^run_id, state: :completed}} =
             Runs.find(id, Runs.timer_idempotency_key(first_occurrence_id))

    assert {:ok, _agent} = Agents.thaw(id)
    assert {:ok, %{runtime: %{state: %{"count" => 2}}}} = Agents.get(id)
  end

  test "database lease state is either complete or clear" do
    id = unique_id("lease-state-invariant")
    current_time = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    context = %{agent_id: id, scope: {Jidoka.Jido, id, nil}, turn_id: "lease-state"}
    signal = Signal.new!("agent.greet", %{"message" => "Lease"}, source: "/tests/lease")

    assert :ok = Schedules.schedule_once(context, 60_000, signal, now: current_time)
    assert {:ok, [schedule]} = Schedules.list(id)

    for assignment <- [
          "lease_id = 'lease', lease_owner = NULL, lease_expires_at = NULL",
          "lease_id = NULL, lease_owner = 'owner', lease_expires_at = NULL",
          "lease_id = NULL, lease_owner = NULL, lease_expires_at = CURRENT_TIMESTAMP",
          "lease_id = 'lease', lease_owner = 'owner', lease_expires_at = NULL",
          "lease_id = 'lease', lease_owner = NULL, lease_expires_at = CURRENT_TIMESTAMP",
          "lease_id = NULL, lease_owner = 'owner', lease_expires_at = CURRENT_TIMESTAMP"
        ] do
      assert {:error, _reason} = update_lease_state(schedule.id, assignment)
    end

    assert {:ok, _result} =
             update_lease_state(
               schedule.id,
               "lease_id = 'lease', lease_owner = 'owner', lease_expires_at = CURRENT_TIMESTAMP"
             )

    assert {:ok, _result} =
             update_lease_state(
               schedule.id,
               "lease_id = NULL, lease_owner = NULL, lease_expires_at = NULL"
             )
  end

  test "a disabled Agent does not wake for due work" do
    id = unique_id("disabled-schedule")
    document = AgentDocuments.scheduler_counter(id, "Disabled")
    assert {:ok, _agent} = Agents.create_and_enable(document)
    assert {:ok, _agent} = arm_schedule(id, 5, 2)
    due_at = due_at(id, 5)
    assert {:ok, _agent} = Agents.disable(id)
    assert {:ok, ref} = Jido.agent_address(Jidoka.Jido, id)

    assert {:ok, %{disabled: 1, delivered: 0}} =
             ScheduleCoordinator.run_once(ScheduleCoordinator, now: due_at)

    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, ref)
    assert {:ok, [_schedule]} = Schedules.due(due_at, 10)
  end

  test "a leased occurrence is released when the Agent becomes disabled" do
    id = unique_id("disabled-after-lease")
    document = AgentDocuments.scheduler_counter(id, "Disabled after lease")
    assert {:ok, _agent} = Agents.create_and_enable(document)
    assert {:ok, _agent} = arm_schedule(id, 16, 2)
    due_at = due_at(id, 16)
    assert {:ok, [schedule]} = Schedules.due(due_at, 1)
    assert {:ok, lease} = Schedules.lease(schedule.id, "disable-after-lease", now: due_at)
    assert {:ok, _agent} = Agents.disable(id)

    assert {:ok, :disabled} = ScheduleDispatcher.dispatch(lease, now: due_at)
    assert {:ok, [released]} = Schedules.due(due_at, 1)
    assert released.lease_id == nil
  end

  test "schedule boundaries reject malformed requests" do
    signal = Signal.new!("agent.greet", %{"message" => "invalid"}, source: "/tests")

    assert {:error, :invalid_schedule_reconciliation} =
             Schedules.reconcile(:invalid, %{}, %{})

    assert {:error, :invalid_schedule_reconciliation} =
             Schedules.reconcile("agent", %{}, %{})

    assert {:error, :invalid_delayed_schedule} = Schedules.schedule_once(%{}, 0, signal)
    assert {:error, :invalid_schedule_due_query} = Schedules.due(:invalid, 0)
    assert {:error, :schedule_not_found} = Schedules.lease("missing", "owner")
    assert {:error, :invalid_schedule_lease} = Schedules.lease(:invalid, "owner")
    assert {:error, :stale_schedule_lease} = Schedules.validate_lease(%{id: "missing"})
    assert {:error, :stale_schedule_lease} = Schedules.acknowledge(:invalid, "occurrence")
    assert {:error, :stale_schedule_lease} = Schedules.release(:invalid)
    assert {:error, :stale_schedule_lease} = Schedules.fail(:invalid, :failure)
    assert {:error, :schedule_not_found} = Schedules.retry_failed("missing")
    assert {:error, :schedule_not_found} = Schedules.retry_failed(:invalid)
    assert {:error, :invalid_misfire_policy} = Schedules.apply_misfire("agent", :invalid)
    assert {:error, :agent_not_found} = Schedules.list(:invalid)
    assert {:error, :invalid_schedule_lease} = ScheduleDispatcher.dispatch(:invalid)

    assert {:error, :invalid_schedule_occurrence} =
             ScheduleDispatcher.occurrence_signal(%{})
  end

  test "a replacement generation fences an old leased occurrence" do
    id = unique_id("generation-fence")
    document = AgentDocuments.scheduler_counter(id, "Generation")
    assert {:ok, _agent} = Agents.create_and_enable(document)
    assert {:ok, _result} = Agents.call(id, "counter.increment", %{"amount" => 1})
    assert {:ok, _agent} = arm_schedule(id, 6, 5)
    current_time = due_at(id, 6)
    assert {:ok, [schedule]} = Schedules.due(current_time, 10)
    assert {:ok, old_lease} = Schedules.lease(schedule.id, "old", now: current_time)

    assert {:ok, _agent} = arm_schedule(id, 7, 9)
    assert %{generation: 7, lease_id: nil} = await_schedule(id, 7)
    assert {:ok, :stale} = ScheduleDispatcher.dispatch(old_lease)
    assert {:ok, %{runtime: %{state: %{"count" => 1}}}} = Agents.get(id)

    assert {:ok, [replacement]} = Schedules.list(id)
    assert replacement.generation == 7
  end

  test "enable applies the configured skip misfire policy" do
    previous = Application.get_env(:jidoka, Schedules)
    Application.put_env(:jidoka, Schedules, misfire_policy: :skip)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:jidoka, Schedules, previous),
        else: Application.delete_env(:jidoka, Schedules)
    end)

    id = unique_id("enable-misfire")

    assert {:ok, _agent} =
             Agents.create_and_enable(AgentDocuments.scheduler_counter(id, "Misfire"))

    assert {:ok, _agent} = arm_schedule(id, 9, 1)
    first_due_at = due_at(id, 9)
    assert {:ok, disabled} = Agents.disable(id)
    current_time = DateTime.add(first_due_at, 1, :millisecond)

    assert {:ok, _enabled} =
             Agents.enable(id,
               expected_stream_version: disabled.stored.stream_version,
               now: current_time
             )

    assert {:ok, []} = Schedules.due(current_time, 10)
    assert %{next_occurrence_at: next_at} = await_schedule(id, 9)
    assert DateTime.compare(next_at, first_due_at) == :gt
  end

  test "definition reset reconciles Timer state" do
    id = unique_id("definition-reset")

    assert {:ok, _agent} =
             Agents.create_and_enable(AgentDocuments.scheduler_counter(id, "Before reset"))

    assert {:ok, _agent} = arm_schedule(id, 10, 1)
    assert %{generation: 10} = await_schedule(id, 10)
    assert {:ok, disabled} = Agents.disable(id)

    replacement = AgentDocuments.scheduler_counter(id, "After reset")

    assert {:ok, _revised} =
             Agents.revise(id, replacement,
               state_policy: :reset,
               expected_stream_version: disabled.stored.stream_version
             )

    assert {:ok, []} = Schedules.list(id)
  end

  test "recurring reconciliation keeps a durable delayed Signal" do
    id = unique_id("delayed-signal")

    assert {:ok, _agent} =
             Agents.create_and_enable(AgentDocuments.scheduler_counter(id, "Delayed"))

    signal =
      Signal.new!("counter.increment", %{"amount" => 2}, source: "/tests/scheduler")

    context = %{
      agent_id: id,
      jido: Jidoka.Jido,
      partition: nil,
      scope: {Jidoka.Jido, id, nil},
      state_version: 0,
      turn_id: "delayed-turn"
    }

    assert :ok = ScheduleDispatcher.schedule(context, 0, signal)
    current_time = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    assert :ok = Schedules.reconcile(id, context, %{}, now: current_time)
    assert {:ok, [%{kind: :once} = once]} = Schedules.list(id)
    assert {:ok, _signal, delivery_key} = ScheduleDispatcher.occurrence_signal(once)

    assert {:ok, %{delivered: 1}} =
             ScheduleCoordinator.run_once(ScheduleCoordinator, now: current_time)

    assert {:ok, []} = Schedules.list(id)
    assert {:ok, %{runtime: %{state: %{"count" => 2}}}} = Agents.get(id)

    assert {:ok, %{state: :completed, workflow_kind: :timer_delivery} = run} =
             Runs.find(id, Runs.timer_idempotency_key(delivery_key))

    assert run.outcome["timer_kind"] == "once"
  end

  test "archive removes all schedules for the Agent" do
    id = unique_id("archive-schedules")

    assert {:ok, _agent} =
             Agents.create_and_enable(AgentDocuments.scheduler_counter(id, "Archive"))

    assert {:ok, _agent} = arm_schedule(id, 8, 1)
    assert %{generation: 8} = await_schedule(id, 8)
    assert {:ok, _agent} = Agents.disable(id)

    assert :ok = Agents.archive(id)
    assert {:ok, []} = Schedules.list(id)
  end

  defp arm_schedule(id, generation, amount) do
    handler = {__MODULE__, self(), make_ref()}
    test_process = self()

    :ok =
      :telemetry.attach(
        handler,
        [:jidoka, :agents, :schedule, :changed],
        fn _event, _measurements, metadata, pid ->
          if metadata.agent_id == id and generation in metadata.generations do
            send(pid, {:schedule_changed, handler, metadata})
          end
        end,
        test_process
      )

    result =
      Agents.call(id, "scheduler.arm", %{
        "generation" => generation,
        "amount" => amount
      })

    assert {:ok, _agent} = result

    assert_receive {:schedule_changed, ^handler,
                    %{operation: :reconcile, agent_id: ^id, generations: generations}}

    assert generation in generations
    :ok = :telemetry.detach(handler)
    result
  end

  defp coordinator_options(opts) do
    Keyword.put_new(opts, :start_run, &Runs.start_timer_delivery/2)
  end

  defp timer_delivery(lease, signal, delivery_key) do
    %{
      agent_id: lease.agent_id,
      delivery_key: delivery_key,
      kind: lease.kind,
      schedule_id: lease.id,
      scheduled_at: lease.next_occurrence_at,
      signal: signal
    }
  end

  defp due_at(id, generation) do
    schedule = await_schedule(id, generation)
    DateTime.add(schedule.next_occurrence_at, 1, :microsecond)
  end

  defp await_schedule(id, generation, attempts \\ 100)

  defp await_schedule(id, generation, _attempts) do
    case Schedules.list(id) do
      {:ok, [%{generation: ^generation} = schedule]} ->
        schedule

      other ->
        flunk("schedule #{generation} for #{id} was not persisted: #{inspect(other)}")
    end
  end

  defp update_lease_state(schedule_id, assignment) do
    Ecto.Adapters.SQL.query(
      Repo,
      "UPDATE jidoka_agent_schedules SET #{assignment} WHERE id = #{@sql_placeholder}",
      [schedule_id],
      mode: :savepoint
    )
  end

  defp unique_id(prefix), do: "#{prefix}-#{System.unique_integer([:positive])}"
end
