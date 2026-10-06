defmodule Jidoka.ApplicationTest do
  use ExUnit.Case, async: true

  alias Jidoka.Agents.Startup

  test "the endpoint follows the synchronous startup gate" do
    children = Jidoka.Application.children()
    startup_index = Enum.find_index(children, &match?({Startup, _opts}, &1))
    endpoint_index = Enum.find_index(children, &(&1 == JidokaWeb.Endpoint))

    assert is_integer(startup_index)
    assert endpoint_index == startup_index + 1
    refute Enum.any?(children, &match?({Task, _operation}, &1))

    if Application.fetch_env!(:jidoka, :storage).target == :desktop do
      lock_index = Enum.find_index(children, &(&1 == Jidoka.Data.DesktopLock))
      repo_index = Enum.find_index(children, &(&1 == Jidoka.SqliteRepo))
      assert lock_index < repo_index
    end
  end

  test "startup stops at the first failed stage" do
    test_process = self()

    assert {:error, {:startup_failed, :seed_import, :seed_failure}} =
             Startup.run(
               schema_check: fn ->
                 send(test_process, :schema_check)
                 :ok
               end,
               seed_import: fn ->
                 send(test_process, :seed_import)
                 {:error, :seed_failure}
               end,
               agent_load: fn ->
                 send(test_process, :agent_load)
                 :ok
               end
             )

    assert_received :schema_check
    assert_received :seed_import
    refute_received :agent_load
  end

  test "a failed startup child never reports success" do
    assert {:error, {:startup_failed, :schema_check, :bad_schema}} =
             Startup.start(
               schema_check: fn -> {:error, :bad_schema} end,
               load_seeds: false,
               load_agents: false
             )
  end

  test "a failed startup gate prevents the next child from starting" do
    test_process = self()
    Process.flag(:trap_exit, true)

    startup =
      {Startup,
       schema_check: fn -> {:error, :bad_schema} end, load_seeds: false, load_agents: false}

    endpoint_probe =
      Supervisor.child_spec(
        {Task, fn -> send(test_process, :endpoint_started) end},
        id: :endpoint_probe
      )

    assert {:error, _reason} =
             Supervisor.start_link([startup, endpoint_probe], strategy: :one_for_one)

    refute_receive :endpoint_started
  end
end
