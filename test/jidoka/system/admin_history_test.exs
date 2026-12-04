defmodule Jidoka.System.AdminHistoryTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Jidoka.Release
  alias Jidoka.System, as: JidokaSystem
  alias Jidoka.System.AdminHistory

  @moduletag :unit

  test "publishes health without including the underlying storage manifest" do
    expect(Release, :audit_report, fn ->
      {:ok, %{compiled_target: :desktop, agent_count: 2, revision_count: 3, private: "discard"}}
    end)

    expect(Release, :audit_report, fn -> {:error, :audit_unavailable} end)

    assert Jidoka.system_health() ==
             %{status: :healthy, target: :desktop, agent_count: 2, revision_count: 3}

    assert Jidoka.system_health() == %{status: :unavailable, error: :audit_unavailable}
  end

  test "returns an empty history when unstarted and accepts telemetry after startup" do
    unless Process.whereis(AdminHistory) do
      assert [] = JidokaSystem.admin_events(:services)
      start_supervised!(JidokaSystem.admin_history_child([]))
    end

    turn_id = Ecto.UUID.generate()
    event = %{turn_id: turn_id, stage: :failed, status: :error, reason: :fixture}
    :telemetry.execute([:jidoka, :runtime, :turn], %{system_time: 123}, event)

    assert Enum.any?(JidokaSystem.admin_events(:services), fn event ->
             match?(
               %{turn_id: ^turn_id, at: 123, stage: :failed, service: "Chat reply queue"},
               event
             )
           end)
  end

  test "retains the latest 1,000 allowed observations and their public fields" do
    event = [:jidoka, :runtime, :turn]
    state = state([])
    measurements = %{system_time: 100}

    for sequence <- 1..1_001 do
      metadata = %{
        turn_id: sequence,
        stage: :retry_scheduled,
        reason: :timed_out,
        model: "private"
      }

      assert :ok = AdminHistory.observe(event, measurements, metadata, self())
    end

    assert :ok =
             AdminHistory.observe(event, measurements, %{turn_id: 1_002, stage: :invalid}, self())

    state =
      Enum.reduce(1..1_001, state, fn sequence, state ->
        assert_received {:observed, %{turn_id: ^sequence} = public}
        refute Map.has_key?(public, :model)
        assert {:noreply, updated} = AdminHistory.handle_info({:observed, public}, state)
        updated
      end)

    refute_received {:observed, _event}
    assert {:reply, history, ^state} = AdminHistory.handle_call({:events, :services}, nil, state)
    assert length(history) == 1_000

    assert List.first(history) ==
             %{
               at: 100,
               turn_id: 2,
               stage: :retry_scheduled,
               reason: :timed_out,
               service: "Chat reply queue"
             }

    assert List.last(history).turn_id == 1_001
  end

  test "observes a service stop and distinguishes its restart from its first start" do
    name = __MODULE__.Service
    label = "Example service"
    child = %{id: Agent, start: {Agent, :start_link, [fn -> nil end, [name: name]]}}
    state = state([{label, name}])
    pid = start_supervised!(child)

    assert {:noreply, state} = AdminHistory.handle_info(:check_services, state)

    [{monitor, {^name, ^label}}] = Map.to_list(state.monitors)
    assert :ok = stop_supervised(Agent)
    assert_receive {:DOWN, ^monitor, :process, ^pid, _reason}

    start_supervised!(child)

    assert {:noreply, updated} =
             AdminHistory.handle_info({:DOWN, monitor, :process, pid, :normal}, state)

    assert {:reply, events, ^updated} =
             AdminHistory.handle_call({:events, :services}, nil, updated)

    assert Enum.map(events, &{&1.stage, &1.service}) ==
             [{:started, label}, {:stopped, label}, {:restarted, label}]
  end

  defp state(services) do
    %{history: :queue.new(), services: services, monitors: %{}, seen: MapSet.new()}
  end
end
