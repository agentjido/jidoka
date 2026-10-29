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
    assert [] = Jidoka.Actors.Store.Sqlite.read_lock_options()
    assert [lock: "FOR UPDATE"] = Jidoka.Actors.Store.Postgres.read_lock_options()

    assert Jidoka.Actors.Store.Sqlite.transaction_contract?(
             Actor,
             ActorEvent,
             Jidoka.Storage.repo()
           )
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

    assert Enum.all?(
             results,
             &match?({:ok, %StoredActor{enabled: true, stream_version: 2}}, &1)
           )

    assert AshData.count(ActorEvent) == 2

    assert %Actor{enabled: true, stream_version: 2, definition_version: 1} =
             AshData.actor("race")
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

      assert %Actor{enabled: false, stream_version: 1, definition_version: 1} =
               AshData.actor("saved")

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

    assert {:ok, %StoredActor{stream_version: 1, definition_version: 1}} =
             Store.create(derived(original))

    assert {:error, :injected_failure} =
             Store.revise(revised,
               on_step: fn
                 :after_event -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredActor{name: "Original", stream_version: 1, definition_version: 1}} =
             Store.get(id)

    assert AshData.count(ActorEvent) == 1

    assert {:ok, %StoredActor{name: "Revised", stream_version: 2, definition_version: 2}} =
             Store.revise(revised)

    assert {:ok, %StoredActor{enabled: true, stream_version: 3, definition_version: 2}} =
             Store.enable(id)

    assert {:error, :injected_failure} =
             Store.disable(id,
               on_step: fn
                 :after_projection -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredActor{enabled: true, stream_version: 3, definition_version: 2}} =
             Store.get(id)

    assert AshData.count(ActorEvent) == 3

    assert {:ok, %StoredActor{enabled: false, stream_version: 4, definition_version: 2}} =
             Store.disable(id)

    assert {:error, :injected_failure} =
             Store.archive(id,
               on_step: fn
                 :after_projection -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredActor{stream_version: 4, definition_version: 2}} = Store.get(id)
    assert AshData.count(ActorEvent) == 4
    assert :ok = Store.archive(id)
    assert {:error, :actor_not_found} = Store.get(id)
    assert AshData.count(ActorEvent) == 5
  end

  test "history returns plain definition values and restore is serialized with writers" do
    id = "restore-lock"
    original = ActorDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _actor} = Store.create(derived(original))
    assert {:ok, _actor} = Store.revise(derived(revised), expected_stream_version: 1)

    assert {:ok,
            [
              %{definition_version: 1, stream_version: 1, document: ^original},
              %{
                definition_version: 2,
                stream_version: 2,
                document: ^revised,
                state_policy: :preserve
              }
            ]} = Store.definition_history(id)

    assert {:ok, %StoredActor{stream_version: 3, definition_version: 3, name: "Original"}} =
             Store.restore(id, 1, derived(original),
               expected_stream_version: 2,
               state_policy: :preserve
             )

    assert {:error, {:actor_definition_not_found, ^id, 99}} =
             Store.restore(id, 99, derived(original),
               expected_stream_version: 3,
               state_policy: :preserve
             )

    assert AshData.count(ActorEvent) == 3
  end

  test "concurrent restores with one stream token produce one ordered head" do
    id = "concurrent-restore"
    original = ActorDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _actor} = Store.create(derived(original))
    assert {:ok, _actor} = Store.revise(derived(revised), expected_stream_version: 1)

    results =
      1..2
      |> Task.async_stream(
        fn _index ->
          Store.restore(id, 1, derived(original),
            expected_stream_version: 2,
            state_policy: :preserve
          )
        end,
        max_concurrency: 2,
        ordered: false,
        timeout: 30_000
      )
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.count(
             results,
             &match?({:ok, %StoredActor{stream_version: 3, definition_version: 3}}, &1)
           ) == 1

    assert Enum.count(
             results,
             &match?({:error, {:actor_stream_version_conflict, ^id, 2, 3}}, &1)
           ) == 1

    assert AshData.count(ActorEvent) == 3
  end

  test "definition completion rolls back and leaves the retryable pending head" do
    id = "completion-failure"
    original = ActorDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _actor} = Store.create(derived(original))

    assert {:ok,
            %StoredActor{
              stream_version: 2,
              definition_version: 2,
              definition_status: :reset_pending
            }} =
             Store.revise(derived(revised),
               expected_stream_version: 1,
               state_policy: :reset
             )

    assert {:error, :injected_completion_failure} =
             Store.definition_prepared(id, 2,
               expected_stream_version: 2,
               on_step: fn
                 :after_projection -> {:error, :injected_completion_failure}
                 _step -> :ok
               end
             )

    assert {:ok,
            %StoredActor{
              stream_version: 2,
              definition_version: 2,
              definition_status: :reset_pending
            }} = Store.get(id)

    assert Enum.map(AshData.events(), & &1.event_type) == [
             "actor.created",
             "actor.revised"
           ]

    assert {:ok, %StoredActor{stream_version: 3, definition_status: :ready}} =
             Store.definition_prepared(id, 2, expected_stream_version: 2)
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

    assert {:ok, %StoredActor{enabled: true, stream_version: 2}} =
             Task.await(writer, 30_000)

    assert {:ok, %{actors: 1, events: 2}} = Task.await(rebuild, 30_000)

    assert {:error, :injected_failure} =
             Store.rebuild(
               on_step: fn
                 :after_projection_delete -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredActor{enabled: true, stream_version: 2}} = Store.get("serialize")
    assert AshData.count(ActorEvent) == 2
  end

  test "audit reads the projection and events from one maintenance snapshot" do
    assert {:ok, _actor} =
             Store.create(derived(ActorDocuments.greeter("audit-lock", "Audit lock")))

    test_process = self()

    writer =
      Task.async(fn ->
        Store.enable("audit-lock",
          on_step: fn
            :after_event ->
              send(test_process, :audit_writer_holds_lock)

              receive do
                :continue_audit_writer -> :ok
              after
                5_000 -> {:error, :barrier_timeout}
              end

            _step ->
              :ok
          end
        )
      end)

    assert_receive :audit_writer_holds_lock, 5_000

    audit =
      Task.async(fn ->
        result = Store.audit_snapshot()
        send(test_process, {:audit_finished, result})
        result
      end)

    refute_receive {:audit_finished, _result}, 50
    send(writer.pid, :continue_audit_writer)

    assert {:ok, %StoredActor{enabled: true, stream_version: 2}} =
             Task.await(writer, 30_000)

    assert {:ok, snapshot} = Task.await(audit, 30_000)
    assert [%StoredActor{enabled: true, stream_version: 2}] = snapshot.actors
    assert [%StoredActor{enabled: true, stream_version: 2}] = snapshot.replayed
    assert Enum.map(snapshot.events, & &1.subject_version) == [1, 2]
  end

  test "definition commands contain callback failures and invalid arguments" do
    assert {:error, :actor_storage_error} =
             Store.with_definition_command("valid", [], fn -> raise "contained" end)

    assert {:error, :actor_storage_error} =
             Store.with_definition_command("valid", [], fn -> throw(:contained) end)

    assert {:error, :actor_not_found} =
             Store.with_definition_command("Invalid", [], fn -> :ok end)

    assert {:error, :actor_storage_error} =
             Store.with_definition_command(:invalid, [], fn -> :ok end)
  end

  test "store callbacks must return the explicit step contract" do
    actor = derived(ActorDocuments.greeter("invalid-step", "Invalid Step"))

    assert {:error, {:invalid_store_step_result, :after_event, :invalid}} =
             Store.create(actor,
               on_step: fn
                 :after_event -> :invalid
                 _step -> :ok
               end
             )

    assert AshData.count(Actor) == 0
    assert AshData.count(ActorEvent) == 0
  end

  test "definition changes require a disabled Actor and a supported state policy" do
    id = "definition-guards"
    original = ActorDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _actor} = Store.create(derived(original))

    assert {:error, {:unsupported_actor_state_policy, :unknown}} =
             Store.revise(derived(revised), state_policy: :unknown)

    assert {:ok, _actor} = Store.enable(id)
    assert {:error, :actor_must_be_disabled} = Store.revise(derived(revised))
    assert {:error, :actor_must_be_disabled} = Store.restore(id, 1, derived(original))
    assert {:error, :actor_must_be_disabled} = Store.archive(id)
  end

  test "reset revisions are retryable only for the same pending definition" do
    id = "pending-retry"
    original = ActorDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _actor} = Store.create(derived(original))

    assert {:ok, pending} =
             Store.revise(derived(revised), expected_stream_version: 1, state_policy: :reset)

    assert pending.definition_status == :reset_pending

    assert {:ok, same} =
             Store.revise(derived(revised),
               expected_stream_version: pending.stream_version,
               state_policy: :reset
             )

    assert same.stream_version == pending.stream_version

    different = Map.put(revised, "description", "Different")

    assert {:error, :actor_definition_reset_conflict} =
             Store.revise(derived(different),
               expected_stream_version: pending.stream_version,
               state_policy: :reset
             )
  end

  test "restore source validates identity, version, and exact document" do
    id = "restore-source"
    original = ActorDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _actor} = Store.create(derived(original))
    assert {:ok, _actor} = Store.revise(derived(revised))

    assert {:ok, {%StoredActor{definition_version: 2}, ^original}} =
             Store.restore_source(id, 1)

    assert {:error, {:actor_definition_not_found, ^id, 99}} =
             Store.restore_source(id, 99)

    mismatched = Map.put(original, "description", "Not the stored source")

    assert {:error, :actor_definition_restore_conflict} =
             Store.restore(id, 1, derived(mismatched))
  end

  test "empty and interrupted imports preserve stream rules" do
    assert :ok = Store.import_missing([])

    pending_id = "pending-import"
    original = ActorDocuments.greeter(pending_id, "Pending")
    revised = Map.put(original, "name", "Pending revised")
    assert {:ok, _actor} = Store.create(derived(original))
    assert {:ok, _actor} = Store.revise(derived(revised), state_policy: :reset)

    assert {:error, {:actor_import_failed, ^pending_id, :actor_definition_pending}} =
             Store.import_missing([derived(revised)])

    missing_id = "projection-missing"
    missing = ActorDocuments.greeter(missing_id, "Missing")
    assert {:ok, _actor} = Store.create(derived(missing))
    assert AshData.delete_actors!() == 2

    assert {:error, {:actor_import_failed, ^missing_id, :actor_projection_missing}} =
             Store.import_missing([derived(missing)])
  end

  test "archived retries enforce the optional stream token" do
    id = "archived-retry"
    assert {:ok, _actor} = Store.create(derived(ActorDocuments.greeter(id, "Archived")))
    assert :ok = Store.archive(id)
    assert :ok = Store.archive(id, expected_stream_version: 1)

    assert {:error, {:actor_stream_version_conflict, ^id, 2, 2}} =
             Store.archive(id, expected_stream_version: 2)
  end

  test "definition history fails closed for a malformed accepted event" do
    id = "malformed-history"

    AshData.create_event!(%{
      subject_type: ActorEvent.subject_type(),
      subject_id: id,
      subject_version: 1,
      event_type: ActorEvent.created_type(),
      event_version: ActorEvent.event_version(),
      data: %{"definition" => %{}, "definition_version" => 2},
      metadata: %{}
    })

    assert {:error, :invalid_actor_definition_history} = Store.definition_history(id)
    assert {:ok, [%{stream_version: 1}]} = Store.event_history(id)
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
