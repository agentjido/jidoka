defmodule Jidoka.RuntimeTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Runtime
  alias JidokaTest.DefinitionFixtures

  @template %{"id" => "fixture/action-session", "vsn" => 1}

  setup do
    start_supervised!(Jidoka.Jido)
    :ok
  end

  test "activates a saved Agent in the Jidoka Jido instance" do
    document = DefinitionFixtures.document("runtime-example", "Runtime example", @template)
    assert {:ok, %{id: id, definition_version: 1}} = Jidoka.create_agent(document)
    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, id)
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)

    assert {:ok, %{definition_version: 1, residency: :active}} =
             Runtime.activate_agent(id, definition_version: 1)

    assert {:ok, pid} = Jido.resolve_agent(Jidoka.Jido, address)
    assert :ok = Jido.AgentServer.await_ready(pid)
  end

  test "concurrent requests for one revision share one ready Agent" do
    document =
      DefinitionFixtures.document("runtime-concurrent", "Concurrent activation", @template)

    assert {:ok, %{id: id, definition_version: 1}} = Jidoka.create_agent(document)
    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, id)
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)

    supervisor = start_supervised!(Task.Supervisor)
    caller = self()

    tasks =
      for _ <- 1..2 do
        Task.Supervisor.async_nolink(supervisor, fn ->
          send(caller, {:ready_to_activate, self()})

          receive do
            :activate ->
              result = Runtime.activate_agent(id, definition_version: 1)
              {result, Jido.resolve_agent(Jidoka.Jido, address)}
          end
        end)
      end

    for %{pid: pid} <- tasks do
      assert_receive {:ready_to_activate, ^pid}, 5_000
    end

    Enum.each(tasks, &send(&1.pid, :activate))

    assert [
             {{:ok, %{definition_version: 1, residency: :active}}, {:ok, first}},
             {{:ok, %{definition_version: 1, residency: :active}}, {:ok, second}}
           ] = Task.await_many(tasks)

    assert first == second
    assert :ok = Jido.AgentServer.await_ready(first)
    assert Jido.resident_agent_count(Jidoka.Jido) == 1
  end
end
