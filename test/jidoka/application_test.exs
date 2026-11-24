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
    assert Jidoka.Onboarding.GuideSession in children
    refute Jidoka.Jido in children
    refute Process.whereis(Jidoka.Jido)
    assert is_pid(Process.whereis(JidokaWeb.Endpoint))
  end

  test "forwards runtime configuration changes to the endpoint" do
    assert :ok = Jidoka.Application.config_change(%{}, %{}, [])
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
               end
             )

    assert_received :schema_check
    assert_received :storage_credentials
    assert_received :object_storage
    assert_received :credential_sync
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
               end
             )

    assert_received :credential_sync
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
               credential_sync: fn -> send(test_process, :credential_sync) end
             )

    assert_received :schema_check
    refute_received :credential_sync
  end

  test "a failed startup child never reports success" do
    assert {:error, {:startup_failed, :schema_check, :bad_schema}} =
             Startup.start(schema_check: fn -> {:error, :bad_schema} end)
  end

  test "startup contains invalid, raised, and thrown stage results" do
    for {operation, expected} <- [
          {fn -> :invalid end, {:invalid_result, :invalid}},
          {fn -> raise "contained" end, {:exception, "contained"}},
          {fn -> throw(:contained) end, {:throw, :contained}}
        ] do
      assert {:error, {:startup_failed, :schema_check, ^expected}} =
               Startup.run(schema_check: operation)
    end
  end

  test "a failed startup gate prevents the next child from starting" do
    test_process = self()
    Process.flag(:trap_exit, true)

    startup =
      {Startup, schema_check: fn -> {:error, :bad_schema} end}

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
