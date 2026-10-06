defmodule Jidoka.Actors.StoreContractTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors.{Actor, ActorEvent, DerivedActor, Lowerer, Store, StoredActor}
  alias JidokaTest.{ActorDocuments, AshData}

  test "get and list return plain Actors in identity order" do
    insert_actor("bravo", true)
    insert_actor("alpha", false)

    assert {:ok, [%StoredActor{id: "alpha"}, %StoredActor{id: "bravo"}]} = Store.list()
    assert {:ok, %StoredActor{id: "alpha", enabled: false}} = Store.get("alpha")
    assert {:error, :actor_not_found} = Store.get("missing")

    assert {:ok, [%StoredActor{id: "bravo", enabled: true}]} = Store.enabled()
  end

  test "read failures do not expose Ash errors" do
    assert {:error, error} = Store.get("Not Valid")
    assert error == :actor_not_found
  end

  test "the selected resources use one transactional Repo" do
    assert :ok = Store.transaction_contract()
  end

  test "create rejects a raw Actor document before storage effects" do
    assert {:error, {:invalid_derived_actor, :expected_derived_actor}} =
             Store.create(ActorDocuments.greeter("raw", "Raw"))

    assert AshData.count(Actor) == 0
    assert AshData.count(ActorEvent) == 0
  end

  test "create rejects a malformed hand-built DerivedActor before storage effects" do
    assert {:ok, valid} = Lowerer.lower(ActorDocuments.greeter("valid", "Valid"))

    malformed =
      valid
      |> Map.from_struct()
      |> Map.put(:id, "different")
      |> then(&struct!(DerivedActor, &1))

    assert {:error, {:invalid_derived_actor, :identity_mismatch}} = Store.create(malformed)

    assert AshData.count(Actor) == 0
    assert AshData.count(ActorEvent) == 0
  end

  test "import rejects raw and malformed values before storage effects" do
    document = ActorDocuments.greeter("raw", "Raw")

    assert {:error, {:invalid_derived_actor, :expected_derived_actor}} =
             Store.import_missing([document])

    valid = derived(document)
    malformed = %{valid | activation: :invalid}

    assert {:error, {:invalid_derived_actor, :invalid_runtime_intent}} =
             Store.import_missing([valid, malformed])

    assert AshData.count(Actor) == 0
    assert AshData.count(ActorEvent) == 0
  end

  test "create rolls back when a step returns an error or raises" do
    actor = derived(ActorDocuments.greeter("rollback", "Rollback"))

    assert {:error, :injected_failure} =
             Store.create(actor,
               on_step: fn
                 :after_event -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert AshData.count(Actor) == 0
    assert AshData.count(ActorEvent) == 0

    assert_raise RuntimeError, "injected exception", fn ->
      Store.create(actor,
        on_step: fn
          :after_projection -> raise "injected exception"
          _step -> :ok
        end
      )
    end

    assert AshData.count(Actor) == 0
    assert AshData.count(ActorEvent) == 0
  end

  test "enable is idempotent under concurrent calls" do
    assert {:ok, _actor} = Store.create(derived(ActorDocuments.greeter("race", "Race")))

    results =
      1..2
      |> Task.async_stream(fn _index -> Store.enable("race") end,
        max_concurrency: 2,
        ordered: false,
        timeout: 30_000
      )
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.all?(results, &match?({:ok, %StoredActor{enabled: true, version: 2}}, &1))
    assert AshData.count(ActorEvent) == 2
    assert %Actor{enabled: true, version: 2} = AshData.actor("race")
  end

  test "a failed enable and import leave no partial write" do
    assert {:ok, _actor} = Store.create(derived(ActorDocuments.greeter("saved", "Saved")))

    for failure_step <- [:after_event, :after_projection] do
      assert {:error, :injected_failure} =
               Store.enable("saved",
                 on_step: fn step ->
                   if step == failure_step, do: {:error, :injected_failure}, else: :ok
                 end
               )

      assert %Actor{enabled: false, version: 1} = AshData.actor("saved")
      assert AshData.count(ActorEvent) == 1
    end

    assert {:ok, alpha} = Lowerer.lower(ActorDocuments.greeter("alpha", "Alpha"))
    assert {:ok, bravo} = Lowerer.lower(ActorDocuments.greeter("bravo", "Bravo"))

    assert {:error, {:actor_import_failed, "alpha", :injected_failure}} =
             Store.import_missing([alpha, bravo],
               on_step: fn
                 :after_projection -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    refute AshData.actor("alpha")
    refute AshData.actor("bravo")
    assert AshData.count(ActorEvent) == 1
  end

  test "revise, disable, and archive keep event and projection writes atomic" do
    id = "lifecycle"
    original = ActorDocuments.greeter(id, "Original")
    revised_document = Map.put(original, "name", "Revised")
    revised = derived(revised_document)

    assert {:ok, %StoredActor{version: 1}} = Store.create(derived(original))

    assert {:error, :injected_failure} =
             Store.revise(revised,
               on_step: fn
                 :after_event -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredActor{name: "Original", version: 1}} = Store.get(id)
    assert AshData.count(ActorEvent) == 1

    assert {:ok, %StoredActor{name: "Revised", version: 2}} = Store.revise(revised)
    assert {:ok, %StoredActor{enabled: true, version: 3}} = Store.enable(id)

    assert {:error, :injected_failure} =
             Store.disable(id,
               on_step: fn
                 :after_projection -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredActor{enabled: true, version: 3}} = Store.get(id)
    assert AshData.count(ActorEvent) == 3

    assert {:ok, %StoredActor{enabled: false, version: 4}} = Store.disable(id)

    assert {:error, :injected_failure} =
             Store.archive(id,
               on_step: fn
                 :after_projection -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredActor{version: 4}} = Store.get(id)
    assert AshData.count(ActorEvent) == 4
    assert :ok = Store.archive(id)
    assert {:error, :actor_not_found} = Store.get(id)
    assert AshData.count(ActorEvent) == 5
  end

  test "concurrent imports use one ordered lock protocol" do
    assert {:ok, alpha} = Lowerer.lower(ActorDocuments.greeter("alpha", "Alpha"))
    assert {:ok, bravo} = Lowerer.lower(ActorDocuments.greeter("bravo", "Bravo"))

    results =
      1..2
      |> Task.async_stream(fn _index -> Store.import_missing([bravo, alpha]) end,
        max_concurrency: 2,
        ordered: false,
        timeout: 30_000
      )
      |> Enum.map(fn {:ok, result} -> result end)

    assert results == [:ok, :ok]
    assert AshData.count(Actor) == 2
    assert AshData.count(ActorEvent) == 4
  end

  test "rebuild serializes with a writer and rolls back a failed replacement" do
    assert {:ok, _actor} =
             Store.create(derived(ActorDocuments.greeter("serialize", "Serialize")))

    test_process = self()

    writer =
      Task.async(fn ->
        Store.enable("serialize",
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

    assert {:ok, %StoredActor{enabled: true, version: 2}} = Task.await(writer, 30_000)
    assert {:ok, %{actors: 1, events: 2}} = Task.await(rebuild, 30_000)

    assert {:error, :injected_failure} =
             Store.rebuild(
               on_step: fn
                 :after_projection_delete -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredActor{enabled: true, version: 2}} = Store.get("serialize")
    assert AshData.count(ActorEvent) == 2
  end

  defp insert_actor(id, enabled) do
    assert {:ok, %StoredActor{id: ^id}} =
             id
             |> ActorDocuments.greeter(String.capitalize(id))
             |> derived()
             |> Store.create()

    if enabled do
      assert {:ok, %StoredActor{id: ^id, enabled: true}} = Store.enable(id)
    end
  end

  defp derived(document, opts \\ []) do
    {:ok, actor} = Lowerer.lower(document, opts)
    actor
  end
end
