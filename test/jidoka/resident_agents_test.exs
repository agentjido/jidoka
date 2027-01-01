defmodule Jidoka.ResidentAgentsTest do
  use ExUnit.Case, async: false

  defmodule Coordinator do
    use Jido.Agent, name: "resident_coordinator"

    state do
      schema Jido.Joi.object(%{value: Jido.Joi.integer()})
    end
  end

  defmodule Host do
    use Jidoka, otp_app: :fixture_host

    @impl Jidoka
    def resident_agents do
      [
        {Coordinator, id: "first", state: %{value: 1}, persistence: false},
        {Coordinator.instantiate!(id: "second", state: %{value: 2}), persistence: false}
      ]
    end
  end

  defmodule InvalidHost do
    use Jidoka, otp_app: :fixture_host

    @impl Jidoka
    def resident_agents,
      do: [{Coordinator, id: "invalid", state: %{value: 0}, jido: AnotherInstance}]
  end

  setup do
    previous = Application.fetch_env!(:jidoka, :jido_enabled)
    on_exit(fn -> Application.put_env(:jidoka, :jido_enabled, previous) end)
    Application.put_env(:jidoka, :jido_enabled, true)
  end

  test "residents are opt-in and cannot override the host instance" do
    assert JidokaTest.EmbeddedRuntime.resident_agents() == []
    assert_raise ArgumentError, ~r/resident Agent/, fn -> children(InvalidHost) end
    Application.put_env(:jidoka, :jido_enabled, false)
    refute Jidoka.Jido in children(InvalidHost)
  end

  test "the instance restarts before either resident is allowed to return" do
    # Use the real instance and resident specs without starting a second database.
    [Jidoka.Jido | rest] = Enum.drop_while(children(Host), &(&1 != Jidoka.Jido))
    [first, second] = Enum.take(rest, -2)
    assert first.restart == :permanent

    instance = Supervisor.child_spec(Jidoka.Jido, start: {__MODULE__, :start_instance, [self()]})

    supervisor =
      start_supervised!(%{
        id: :residents,
        start: {Supervisor, :start_link, [[instance, first, second], [strategy: :rest_for_one]]},
        type: :supervisor,
        restart: :temporary
      })

    one = ready("first", 1)
    two = ready("second", 2)
    event = [:jido, :agent_server, :lifecycle, :start]
    listener = :telemetry_test.attach_event_handlers(self(), [event])
    on_exit(fn -> :telemetry.detach(listener) end)
    ref = Process.monitor(two)
    :ok = Jido.stop_agent(Jidoka.Jido, two)
    assert_receive {:DOWN, ^ref, :process, ^two, _}, 2000
    assert_receive {^event, ^listener, _, _}, 2000
    Supervisor.which_children(supervisor)
    assert ready("first", 1) == one
    assert ready("second", 2) != two

    first_ref = Process.monitor(one)
    old = Process.whereis(Jidoka.Jido)
    :ok = Supervisor.stop(old)
    assert_receive {:restarting, ^supervisor}, 2000
    assert_receive {:DOWN, ^first_ref, :process, ^one, _}, 2000
    refute Process.whereis(Jidoka.Jido)
    send(supervisor, :continue)
    Supervisor.which_children(supervisor)
    assert Process.whereis(Jidoka.Jido) != old
    assert ready("first", 1) != one
    ready("second", 2)
  end

  def start_instance(owner) do
    if Process.put(:started, true) do
      send(owner, {:restarting, self()})

      receive do
        :continue -> :ok
      after
        2000 -> raise "restart gate timed out"
      end
    end

    Jidoka.Jido.start_link([])
  end

  defp children(host), do: Jidoka.Supervisor.children(host_declarations: {host, :fixture_host})

  defp ready(id, value) do
    pid = Jido.whereis_agent(Jidoka.Jido, id)
    assert is_pid(pid)
    assert :ok = Jido.AgentServer.await_ready(pid)
    assert Jido.AgentServer.snapshot(pid).agent.state.value == value
    pid
  end
end
