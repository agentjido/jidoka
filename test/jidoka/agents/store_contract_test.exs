defmodule Jidoka.Agents.StoreContractTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Agents.{Agent, AgentEvent, Lowerer, Store, StoredAgent}
  alias JidokaTest.{AgentDocuments, AshData}

  test "get and list return plain Agents in identity order" do
    insert_agent("bravo", true)
    insert_agent("alpha", false)

    assert {:ok, [%StoredAgent{id: "alpha"}, %StoredAgent{id: "bravo"}]} = Store.list()
    assert {:ok, %StoredAgent{id: "alpha", enabled: false}} = Store.get("alpha")
    assert {:error, :agent_not_found} = Store.get("missing")

    assert {:ok, [%StoredAgent{id: "bravo", enabled: true}]} = Store.enabled()
  end

  test "read failures do not expose Ash errors" do
    assert {:error, error} = Store.get("Not Valid")
    refute is_struct(error)
    assert error == :agent_not_found
  end

  test "the selected resources use one transactional Repo" do
    assert :ok = Store.transaction_contract()
  end

  test "save rolls back when a step returns an error or raises" do
    document = AgentDocuments.greeter("rollback", "Rollback")

    assert {:error, :injected_failure} =
             Store.save(document,
               on_step: fn
                 :after_event -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert AshData.count(Agent) == 0
    assert AshData.count(AgentEvent) == 0

    assert_raise RuntimeError, "injected exception", fn ->
      Store.save(document,
        on_step: fn
          :after_projection -> raise "injected exception"
          _step -> :ok
        end
      )
    end

    assert AshData.count(Agent) == 0
    assert AshData.count(AgentEvent) == 0
  end

  test "start is idempotent under concurrent calls" do
    assert {:ok, _agent} = Store.save(AgentDocuments.greeter("race", "Race"))

    results =
      1..2
      |> Task.async_stream(fn _index -> Store.start("race") end,
        max_concurrency: 2,
        ordered: false,
        timeout: 30_000
      )
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.all?(results, &match?({:ok, %StoredAgent{enabled: true, version: 2}}, &1))
    assert AshData.count(AgentEvent) == 2
    assert %Agent{enabled: true, version: 2} = AshData.agent("race")
  end

  test "a failed start and import leave no partial write" do
    assert {:ok, _agent} = Store.save(AgentDocuments.greeter("saved", "Saved"))

    for failure_step <- [:after_event, :after_projection] do
      assert {:error, :injected_failure} =
               Store.start("saved",
                 on_step: fn step ->
                   if step == failure_step, do: {:error, :injected_failure}, else: :ok
                 end
               )

      assert %Agent{enabled: false, version: 1} = AshData.agent("saved")
      assert AshData.count(AgentEvent) == 1
    end

    assert {:ok, alpha} = Lowerer.lower(AgentDocuments.greeter("alpha", "Alpha"))
    assert {:ok, bravo} = Lowerer.lower(AgentDocuments.greeter("bravo", "Bravo"))

    assert {:error, {:agent_import_failed, "alpha", :injected_failure}} =
             Store.import_missing([alpha, bravo],
               on_step: fn
                 :after_projection -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    refute AshData.agent("alpha")
    refute AshData.agent("bravo")
    assert AshData.count(AgentEvent) == 1
  end

  test "concurrent imports use one ordered lock protocol" do
    assert {:ok, alpha} = Lowerer.lower(AgentDocuments.greeter("alpha", "Alpha"))
    assert {:ok, bravo} = Lowerer.lower(AgentDocuments.greeter("bravo", "Bravo"))

    results =
      1..2
      |> Task.async_stream(fn _index -> Store.import_missing([bravo, alpha]) end,
        max_concurrency: 2,
        ordered: false,
        timeout: 30_000
      )
      |> Enum.map(fn {:ok, result} -> result end)

    assert results == [:ok, :ok]
    assert AshData.count(Agent) == 2
    assert AshData.count(AgentEvent) == 4
  end

  test "rebuild serializes with a writer and rolls back a failed replacement" do
    assert {:ok, _agent} = Store.save(AgentDocuments.greeter("serialize", "Serialize"))
    test_process = self()

    writer =
      Task.async(fn ->
        Store.start("serialize",
          on_step: fn
            :after_event ->
              send(test_process, :writer_holds_lock)

              receive do
                :continue_writer -> :ok
              after
                5_000 -> {:error, :barrier_timeout}
              end

            _step ->
              :ok
          end
        )
      end)

    assert_receive :writer_holds_lock, 5_000

    rebuild =
      Task.async(fn ->
        result = Store.rebuild()
        send(test_process, {:rebuild_finished, result})
        result
      end)

    refute_receive {:rebuild_finished, _result}, 50
    send(writer.pid, :continue_writer)

    assert {:ok, %StoredAgent{enabled: true, version: 2}} = Task.await(writer, 30_000)
    assert {:ok, %{agents: 1, events: 2}} = Task.await(rebuild, 30_000)

    assert {:error, :injected_failure} =
             Store.rebuild(
               on_step: fn
                 :after_projection_delete -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredAgent{enabled: true, version: 2}} = Store.get("serialize")
    assert AshData.count(AgentEvent) == 2
  end

  defp insert_agent(id, enabled) do
    assert {:ok, %StoredAgent{id: ^id}} =
             id
             |> AgentDocuments.greeter(String.capitalize(id))
             |> Store.save()

    if enabled do
      assert {:ok, %StoredAgent{id: ^id, enabled: true}} = Store.start(id)
    end
  end
end
