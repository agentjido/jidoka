defmodule Jidoka.ApplicationTest do
  use ExUnit.Case, async: true

  alias Jidoka.Startup

  test "the endpoint follows the synchronous startup gate" do
    children = Jidoka.Application.children()
    startup_index = Enum.find_index(children, &match?({Startup, _opts}, &1))
    endpoint_index = Enum.find_index(children, &(&1 == JidokaWeb.Endpoint))

    assert is_integer(startup_index)
    assert endpoint_index == startup_index + 1
    refute Enum.any?(children, &match?({Task, _operation}, &1))

    assert Jidoka.Storage.repo() in children
    assert JidokaOps.MCP.Supervisor in children

    assert {Jidoka.Agents.ScheduleCoordinator, schedule_options} =
             Enum.find(children, &match?({Jidoka.Agents.ScheduleCoordinator, _opts}, &1))

    assert is_function(schedule_options[:start_run], 2)
    assert Jidoka.Ingress.DeliveryCoordinator in children
    assert Jidoka.Sessions.RecoveryCoordinator in children
    assert Jidoka.Chat.RecoveryCoordinator in children
    assert Jidoka.Runs.RecoveryCoordinator in children
    assert Enum.at(children, 1) == Jidoka.Vault
    assert Enum.at(children, 2) == Jidoka.Storage.repo()

    assert {Task.Supervisor,
            [
              name: Jidoka.Capabilities.ActionTestSupervisor,
              max_children: 4
            ]} in children

    jido_index = Enum.find_index(children, &(&1 == Jidoka.Jido))

    runtime_tasks_index =
      Enum.find_index(
        children,
        &match?({Task.Supervisor, [name: Jidoka.RuntimeTaskSupervisor]}, &1)
      )

    guide_index = Enum.find_index(children, &(&1 == Jidoka.Onboarding.GuideSession))

    schedule_tasks_index =
      Enum.find_index(
        children,
        &match?({Task.Supervisor, [name: Jidoka.Agents.ScheduleTaskSupervisor]}, &1)
      )

    coordinator_index =
      Enum.find_index(children, &match?({Jidoka.Agents.ScheduleCoordinator, _opts}, &1))

    ingress_tasks_index =
      Enum.find_index(
        children,
        &match?({Task.Supervisor, [name: Jidoka.Ingress.DeliveryTaskSupervisor]}, &1)
      )

    ingress_coordinator_index =
      Enum.find_index(children, &(&1 == Jidoka.Ingress.DeliveryCoordinator))

    session_recovery_tasks_index =
      Enum.find_index(
        children,
        &match?({Task.Supervisor, [name: Jidoka.Sessions.RecoveryTaskSupervisor]}, &1)
      )

    session_recovery_index =
      Enum.find_index(children, &(&1 == Jidoka.Sessions.RecoveryCoordinator))

    chat_recovery_tasks_index =
      Enum.find_index(
        children,
        &match?({Task.Supervisor, [name: Jidoka.Chat.RecoveryTaskSupervisor]}, &1)
      )

    chat_recovery_index =
      Enum.find_index(children, &(&1 == Jidoka.Chat.RecoveryCoordinator))

    run_recovery_tasks_index =
      Enum.find_index(
        children,
        &match?({Task.Supervisor, [name: Jidoka.Runs.RecoveryTaskSupervisor]}, &1)
      )

    run_recovery_index =
      Enum.find_index(children, &(&1 == Jidoka.Runs.RecoveryCoordinator))

    assert runtime_tasks_index == jido_index + 1
    assert guide_index == runtime_tasks_index + 1
    assert schedule_tasks_index == guide_index + 1
    assert coordinator_index == schedule_tasks_index + 1
    assert ingress_tasks_index == coordinator_index + 1
    assert ingress_coordinator_index == ingress_tasks_index + 1
    assert session_recovery_tasks_index == ingress_coordinator_index + 1
    assert session_recovery_index == session_recovery_tasks_index + 1
    assert chat_recovery_tasks_index == session_recovery_index + 1
    assert chat_recovery_index == chat_recovery_tasks_index + 1
    assert run_recovery_tasks_index == chat_recovery_index + 1
    assert run_recovery_index == run_recovery_tasks_index + 1
    assert run_recovery_index < startup_index

    assert {Startup, _startup_options} = Enum.at(children, startup_index)
    assert is_pid(Process.whereis(JidokaOps.MCP.Supervisor))
    assert is_pid(Process.whereis(JidokaOps.MCP.Runtime))
  end

  test "forwards runtime configuration changes to the endpoint" do
    assert :ok = Jidoka.Application.config_change(%{}, %{}, [])
  end

  test "durable scheduling replaces local timers and uses idle hibernation" do
    agent_server = Keyword.fetch!(Jidoka.Jido.config(), :agent_server)

    assert agent_server[:persistence] == :inherit
    assert agent_server[:idle_timeout] == 60_000
    assert agent_server[:idle_policy] == :hibernate

    assert agent_server[:plugin_runtime_options] == [
             {Jido.Plugin.Timer, [delivery_adapter: Jidoka.Agents.ScheduleDispatcher]}
           ]
  end

  test "startup stops at the first failed stage" do
    test_process = self()

    assert {:error, {:startup_failed, :credential_sync, :credential_failure}} =
             Startup.run(
               schema_check: fn ->
                 send(test_process, :schema_check)
                 :ok
               end,
               storage_credentials: fn ->
                 send(test_process, :storage_credentials)
                 :ok
               end,
               object_storage: fn ->
                 send(test_process, :object_storage)
                 :ok
               end,
               credential_sync: fn ->
                 send(test_process, :credential_sync)
                 {:error, :credential_failure}
               end,
               runtime_reconcile: fn ->
                 send(test_process, :runtime_reconcile)
                 :ok
               end
             )

    assert_received :schema_check
    assert_received :storage_credentials
    assert_received :object_storage
    assert_received :credential_sync
    refute_received :runtime_reconcile
  end

  test "startup runs storage and application checks in order" do
    test_process = self()

    assert :ok =
             Startup.run(
               schema_check: fn ->
                 send(test_process, :schema_check)
                 :ok
               end,
               storage_credentials: fn ->
                 assert_received :schema_check
                 send(test_process, :storage_credentials)
                 :ok
               end,
               object_storage: fn ->
                 assert_received :storage_credentials
                 send(test_process, :object_storage)
                 :ok
               end,
               credential_sync: fn ->
                 assert_received :object_storage
                 send(test_process, :credential_sync)
                 :ok
               end,
               runtime_reconcile: fn ->
                 assert_received :credential_sync
                 send(test_process, :runtime_reconcile)
                 :ok
               end
             )

    assert_received :runtime_reconcile
  end

  test "startup stops when object storage is not ready" do
    test_process = self()

    assert {:error, {:startup_failed, :object_storage, :s3_unavailable}} =
             Startup.run(
               schema_check: fn ->
                 send(test_process, :schema_check)
                 :ok
               end,
               storage_credentials: fn -> :ok end,
               object_storage: fn -> {:error, :s3_unavailable} end,
               credential_sync: fn -> send(test_process, :credential_sync) end,
               reconcile_runtime: false
             )

    assert_received :schema_check
    refute_received :credential_sync
  end

  test "a failed startup child never reports success" do
    assert {:error, {:startup_failed, :schema_check, :bad_schema}} =
             Startup.start(
               schema_check: fn -> {:error, :bad_schema} end,
               reconcile_runtime: false
             )
  end

  test "startup contains invalid, raised, and thrown stage results" do
    for {operation, expected} <- [
          {fn -> :invalid end, {:invalid_result, :invalid}},
          {fn -> raise "contained" end, {:exception, "contained"}},
          {fn -> throw(:contained) end, {:throw, :contained}}
        ] do
      assert {:error, {:startup_failed, :schema_check, ^expected}} =
               Startup.run(
                 schema_check: operation,
                 reconcile_runtime: false
               )
    end
  end

  test "a failed startup gate prevents the next child from starting" do
    test_process = self()
    Process.flag(:trap_exit, true)

    startup =
      {Startup, schema_check: fn -> {:error, :bad_schema} end, reconcile_runtime: false}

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
