defmodule Jidoka.Agents.SchedulesTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jidoka.Agents
  alias Jidoka.Agents.{ScheduleCoordinator, ScheduleDispatcher, Schedules}
  alias Jidoka.Capabilities
  alias Jidoka.Runtime
  alias JidokaTest.Actions.ArmSchedule
  alias JidokaTest.AgentDocuments

  setup do
    :ok =
      Capabilities.register(%{
        {"tests/actions/arm-schedule", 1} => {:action, ArmSchedule}
      })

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

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Agents.call(id, "counter.increment", %{})

    assert {:ok, _agent} = arm_schedule(id, 1, 3)
    due_at = due_at(id, 1)
    assert {:ok, stable_ref} = Jidoka.Jido.agent_ref(id)
    assert {:ok, %{status: :hibernated}} = Agents.hibernate(id)
    assert {:error, :not_found} = Jidoka.Jido.resolve_agent(stable_ref)

    assert {:ok, %{delivered: 1}} =
             ScheduleCoordinator.run_once(ScheduleCoordinator, now: due_at)

    assert {:ok, ^stable_ref} = Jidoka.Jido.agent_ref(id)
    assert {:ok, _pid} = Jidoka.Jido.resolve_agent(stable_ref)

    assert {:ok, %{runtime: %{state: %{"count" => 9}}}} = Agents.get(id)
  end

  test "a running Agent receives a scheduled Signal without process replacement" do
    id = unique_id("scheduled-running")
    document = AgentDocuments.scheduler_counter(id, "Running")
    assert {:ok, _agent} = Agents.create_and_enable(document)
    assert {:ok, _result} = Agents.call(id, "counter.increment", %{"amount" => 1})
    assert {:ok, _agent} = arm_schedule(id, 2, 4)
    due_at = due_at(id, 2)
    assert {:ok, ref} = Jidoka.Jido.agent_ref(id)
    assert {:ok, before_pid} = Jidoka.Jido.resolve_agent(ref)

    assert {:ok, %{delivered: 1}} =
             ScheduleCoordinator.run_once(ScheduleCoordinator, now: due_at)

    assert {:ok, ^before_pid} = Jidoka.Jido.resolve_agent(ref)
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

    name = String.to_atom("schedule_coordinator_#{System.unique_integer([:positive])}")
    child = Supervisor.child_spec({ScheduleCoordinator, name: name, enabled: false}, id: name)
    start_supervised!(child)
    assert :ok = stop_supervised(name)
    start_supervised!(child)

    assert {:ok, %{delivered: 1}} = ScheduleCoordinator.run_once(name, now: due_at)
    assert {:ok, []} = Schedules.due(due_at, 10)
  end

  test "coordinator becomes idle without schedules and can be woken" do
    name = String.to_atom("schedule_coordinator_#{System.unique_integer([:positive])}")

    child =
      Supervisor.child_spec(
        {ScheduleCoordinator, name: name, enabled: true, poll_interval: 60_000},
        id: name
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

  test "lease expiry retries the same Jido occurrence ID" do
    id = unique_id("lease-retry")

    assert {:ok, _agent} =
             Agents.create_and_enable(AgentDocuments.scheduler_counter(id, "Lease"))

    assert {:ok, _agent} = arm_schedule(id, 4, 2)
    current_time = due_at(id, 4)
    assert {:ok, [schedule]} = Schedules.due(current_time, 10)

    assert {:ok, first} =
             Schedules.lease(schedule.id, "first", now: current_time, lease_ms: 1_000)

    assert {:ok, _first_signal, first_occurrence_id} =
             ScheduleDispatcher.occurrence_signal(first)

    retry_time = DateTime.add(current_time, 2, :second)

    assert {:ok, second} =
             Schedules.lease(schedule.id, "second", now: retry_time, lease_ms: 1_000)

    assert first.lease_id != second.lease_id

    assert {:ok, _second_signal, second_occurrence_id} =
             ScheduleDispatcher.occurrence_signal(second)

    assert second_occurrence_id == first_occurrence_id
  end

  test "a disabled Agent does not wake for due work" do
    id = unique_id("disabled-schedule")
    document = AgentDocuments.scheduler_counter(id, "Disabled")
    assert {:ok, _agent} = Agents.create_and_enable(document)
    assert {:ok, _agent} = arm_schedule(id, 5, 2)
    due_at = due_at(id, 5)
    assert {:ok, _agent} = Agents.disable(id)
    assert {:ok, ref} = Jidoka.Jido.agent_ref(id)

    assert {:ok, %{disabled: 1, delivered: 0}} =
             ScheduleCoordinator.run_once(ScheduleCoordinator, now: due_at)

    assert {:error, :not_found} = Jidoka.Jido.resolve_agent(ref)
    assert {:ok, [_schedule]} = Schedules.due(due_at, 10)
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
    wait_until(first_due_at)

    assert {:ok, _enabled} =
             Agents.enable(id, expected_stream_version: disabled.stored.stream_version)

    current_time = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    assert {:ok, []} = Schedules.due(current_time, 10)
    assert %{next_occurrence_at: next_at} = await_schedule(id, 9)
    assert DateTime.compare(next_at, first_due_at) == :gt
  end

  test "definition reset reconciles Scheduler state" do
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

    current_time = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    assert :ok = Schedules.schedule_once(context, 0, signal, now: current_time)
    assert :ok = Schedules.reconcile(id, context, %{}, now: current_time)
    assert {:ok, [%{kind: :once}]} = Schedules.list(id)

    assert {:ok, %{delivered: 1}} =
             ScheduleCoordinator.run_once(ScheduleCoordinator, now: current_time)

    assert {:ok, []} = Schedules.list(id)
    assert {:ok, %{runtime: %{state: %{"count" => 2}}}} = Agents.get(id)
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
    Agents.call(id, "scheduler.arm", %{
      "generation" => generation,
      "amount" => amount
    })
  end

  defp due_at(id, generation) do
    schedule = await_schedule(id, generation)
    DateTime.add(schedule.next_occurrence_at, 1, :microsecond)
  end

  defp await_schedule(id, generation, attempts \\ 100)

  defp await_schedule(id, generation, attempts) when attempts > 0 do
    case Schedules.list(id) do
      {:ok, [%{generation: ^generation} = schedule]} ->
        schedule

      _other ->
        Process.sleep(10)
        await_schedule(id, generation, attempts - 1)
    end
  end

  defp await_schedule(id, generation, 0) do
    flunk("schedule #{generation} for #{id} did not persist")
  end

  defp wait_until(time) do
    remaining = DateTime.diff(time, DateTime.utc_now(), :millisecond)
    if remaining >= 0, do: Process.sleep(remaining + 2)
  end

  defp unique_id(prefix), do: "#{prefix}-#{System.unique_integer([:positive])}"
end
