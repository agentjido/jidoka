defmodule Jidoka.Agents.StoreContractTest do
  use Jidoka.DataCase, async: false

  alias Jidoka.Agents.{Lowerer, Store, StoredAgent}
  alias Jidoka.Agents.Legacy.{Agent, AgentEvent}
  alias JidokaTest.AgentDocuments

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

    assert Repo.aggregate(Agent, :count) == 0
    assert Repo.aggregate(AgentEvent, :count) == 0

    assert_raise RuntimeError, "injected exception", fn ->
      Store.save(document,
        on_step: fn
          :after_projection -> raise "injected exception"
          _step -> :ok
        end
      )
    end

    assert Repo.aggregate(Agent, :count) == 0
    assert Repo.aggregate(AgentEvent, :count) == 0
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
    assert Repo.aggregate(AgentEvent, :count) == 2
    assert %Agent{enabled: true, version: 2} = Repo.get!(Agent, "race")
  end

  test "a failed start and import leave no partial write" do
    assert {:ok, _agent} = Store.save(AgentDocuments.greeter("saved", "Saved"))

    assert {:error, :injected_failure} =
             Store.start("saved",
               on_step: fn
                 :after_event -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert %Agent{enabled: false, version: 1} = Repo.get!(Agent, "saved")
    assert Repo.aggregate(AgentEvent, :count) == 1

    assert {:ok, alpha} = Lowerer.lower(AgentDocuments.greeter("alpha", "Alpha"))
    assert {:ok, bravo} = Lowerer.lower(AgentDocuments.greeter("bravo", "Bravo"))

    assert {:error, {:agent_import_failed, "alpha", :injected_failure}} =
             Store.import_missing([alpha, bravo],
               on_step: fn
                 :after_projection -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    refute Repo.get(Agent, "alpha")
    refute Repo.get(Agent, "bravo")
    assert Repo.aggregate(AgentEvent, :count) == 1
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
    assert Repo.aggregate(Agent, :count) == 2
    assert Repo.aggregate(AgentEvent, :count) == 4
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
    assert Repo.aggregate(AgentEvent, :count) == 2
  end

  defp insert_agent(id, enabled) do
    changeset =
      id
      |> AgentDocuments.greeter(String.capitalize(id))
      |> Agent.create_changeset(enabled: enabled, version: if(enabled, do: 2, else: 1))

    assert {:ok, %Agent{id: ^id}} = Repo.insert(changeset)
  end
end
