defmodule Jidoka.Runtime.HeadlessUnitTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Jido.Agent.Address
  alias Jido.Signal
  alias Jidoka.Runtime
  alias Jidoka.Runtime.{HeadlessSchedule, HeadlessTasks, SessionStore, SessionTurn}

  @moduletag :unit
  @agent "offline"
  @turn "task-1"

  setup :set_mimic_global

  setup do
    start_supervised!(Runtime.headless_task_child())
    address = Address.new!(namespace: "jidoka", id: @agent)
    stub(Jido, :agent_address, fn Jidoka.Jido, @agent -> {:ok, address} end)
    signal = Signal.new!("fixture.request", %{input: "one"}, id: @turn, source: "/test")
    %{signal: signal}
  end

  test "a background retry returns its receipt before the delivery callback finishes", %{
    signal: signal
  } do
    caller = self()
    result = %{"status" => "completed", "turn_id" => @turn, "caller" => caller}

    expect(SessionStore, :headless_request, fn @agent, @turn, {:legacy, ^signal} ->
      {:ok, result}
    end)

    expect(Jido, :turn_result, fn _, _, @turn -> {:error, :not_found} end)
    assert Runtime.headless_status(@agent) == :idle

    assert {:ok, %{agent_id: @agent, replayed?: true, session_id: id}} =
             Runtime.start_headless(@agent, signal, result: {__MODULE__, :hold})

    assert id == SessionStore.headless_id(@agent, @turn)
    assert_receive {:waiting, pid}
    assert Runtime.headless_status(@agent) == :running
    assert {:error, :busy} = Runtime.start_headless(@agent, signal)
    ref = Process.monitor(pid)
    send(pid, :finish)
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    assert Runtime.headless_status(@agent) == :ready
    assert {:error, :invalid_session_page} = Runtime.headless_sessions(@agent, limit: 0)
    assert {:error, :invalid_agent_id} = Runtime.subscribe_headless_runs("")
    assert {:error, :invalid_agent_id} = Runtime.headless_sessions("")
  end

  def hold(%{"caller" => caller}) do
    send(caller, {:waiting, self()})

    receive do
      :finish -> :ok
    end
  end

  test "failed storage does not admit a new turn", %{signal: signal} do
    expect(SessionStore, :headless_request, fn @agent, @turn, {:legacy, ^signal} ->
      {:error, :offline}
    end)

    assert {:error, :offline} = Runtime.start_headless(@agent, signal)

    assert_raise RuntimeError, "delivery error", fn ->
      HeadlessTasks.track("other", fn -> raise "delivery error" end)
    end

    assert :failed = HeadlessTasks.status("other")
    expect(SessionStore, :headless_outcome, fn @agent, @turn -> {:error, :session_not_found} end)
    assert {:error, :session_not_found} = Runtime.headless_outcome(@agent, @turn)
  end

  test "a schedule does not repeat the current slot or overlap pending work" do
    opts = [
      id: "report",
      interval: 86_400_000,
      agent: @agent,
      signal: {__MODULE__, :scheduled},
      result: {__MODULE__, :hold}
    ]

    assert %{id: {HeadlessSchedule, "report"}} = Runtime.headless_schedule(opts)
    assert {:ok, state} = HeadlessSchedule.init(opts)
    assert_received :poll
    caller = self()

    expect(Runtime, :run_headless, fn @agent, signal, options ->
      assert options[:result] == {__MODULE__, :hold}
      send(caller, {:scheduled, signal.id})
      {:ok, %{}}
    end)

    assert {:noreply, %{task: {ref, slot}} = busy} = HeadlessSchedule.handle_info(:poll, state)
    assert {:noreply, ^busy} = HeadlessSchedule.handle_info(:poll, busy)
    assert_receive {:scheduled, id}
    assert id == "schedule/report/#{slot * state.interval}"
    assert_receive {^ref, :ok} = reply

    assert {:noreply, %{done_slot: ^slot, task: nil} = done} =
             HeadlessSchedule.handle_info(reply, busy)

    assert {:noreply, ^done} = HeadlessSchedule.handle_info(:poll, done)

    assert {:noreply, ^state} =
             HeadlessSchedule.handle_info({:DOWN, ref, :process, self(), :failed}, busy)
  end

  test "a builder cannot change the current slot ID, even after missing a slot" do
    opts = [
      id: "bad",
      interval: 86_400_000,
      agent: @agent,
      signal: {__MODULE__, :wrong_slot},
      result: {__MODULE__, :hold}
    ]

    reject(&Runtime.run_headless/3)
    assert {:ok, state} = HeadlessSchedule.init(opts)
    assert_received :poll

    assert {:noreply, %{task: {ref, current}} = busy} =
             HeadlessSchedule.handle_info(:poll, %{state | done_slot: 1})

    assert current > 2
    assert_receive {^ref, {:error, :schedule_id_mismatch}} = reply
    assert {:noreply, %{task: nil, done_slot: 1}} = HeadlessSchedule.handle_info(reply, busy)
  end

  def wrong_slot(_), do: scheduled("wrong")

  def scheduled(id),
    do: {:ok, Signal.new!("fixture.request", %{input: "report"}, id: id, source: "/test")}

  test "multipart inputs accept only text outside Chat" do
    request = fn input -> Signal.new!("jido.ai.request", %{input: input}, source: "/test") end

    assert {:ok, "one\ntwo"} =
             SessionTurn.input(
               request.([%{type: :text, text: "one"}, %{"type" => "text", "text" => "two"}])
             )

    for invalid <- [[], [%{type: :image, text: "image"}], [nil], %{}] do
      assert {:error, :invalid_session_input} = SessionTurn.input(request.(invalid))
    end
  end
end
