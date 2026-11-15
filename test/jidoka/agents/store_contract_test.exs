defmodule Jidoka.Agents.StoreContractTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal

  alias Jidoka.Agents.{
    Agent,
    AgentDeletion,
    AgentEvent,
    AgentOperation,
    AgentProvisioning,
    DerivedAgent,
    Lowerer,
    Schedule,
    Schedules,
    Store
  }

  alias Jidoka.Agents.StoredAgent
  alias JidokaTest.{AgentDocuments, AshData}

  test "the Agent persistence resources have no public Ash actions" do
    for resource <- [
          Agent,
          AgentDeletion,
          AgentEvent,
          AgentOperation,
          AgentProvisioning,
          Schedule
        ] do
      assert Ash.Resource.Info.public_actions(resource) == []
    end
  end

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
    assert error == :agent_not_found
  end

  test "the selected resources use one transactional Repo" do
    assert :ok = Store.transaction_contract()
    assert [] = Jidoka.Agents.Store.Sqlite.read_lock_options()
    assert [lock: "FOR UPDATE"] = Jidoka.Agents.Store.Postgres.read_lock_options()

    backend =
      Map.fetch!(
        %{
          desktop: Jidoka.Agents.Store.Sqlite,
          server: Jidoka.Agents.Store.Postgres
        },
        Jidoka.Storage.target()
      )

    assert backend.transaction_contract?(
             [Agent, AgentDeletion, AgentEvent, AgentOperation, AgentProvisioning, Schedule],
             Jidoka.Storage.repo()
           )
  end

  test "Agent operations are exact, durable, and do not expose Ash records" do
    signal = %{
      "specversion" => "1.0",
      "id" => Ecto.UUID.generate(),
      "source" => "/tests/operations",
      "type" => "agent.greet",
      "data" => %{"message" => "Hello"}
    }

    assert {:ok, operation} = Store.put_operation("operation", "request-1", signal)
    assert %Jidoka.Agents.Operation{state: :pending, signal: ^signal} = operation
    refute match?(%AgentOperation{}, operation)

    assert {:ok, ^operation} = Store.put_operation("operation", "request-1", signal)

    assert {:error, {:agent_operation_idempotency_conflict, operation_id}} =
             Store.put_operation(
               "operation",
               "request-1",
               put_in(signal, ["data", "message"], "Different")
             )

    assert operation_id == operation.id
    assert {:ok, %{state: :submitted}} = Store.operation_submitted(operation.id)

    result = %{
      "turn_id" => operation.id,
      "status" => "committed",
      "durability" => "durable",
      "completed_at_ms" => 42,
      "reply" => nil,
      "error" => nil,
      "effects" => "none"
    }

    assert {:ok, terminal} = Store.complete_operation(operation.id, result)
    assert terminal.state == :terminal
    assert terminal.result_status == :committed
    assert terminal.result == result

    assert {:ok, acknowledged} = Store.acknowledge_operation(operation.id)
    assert acknowledged.state == :acknowledged
    assert %DateTime{} = acknowledged.acknowledged_at
    assert {:ok, ^acknowledged} = Store.acknowledge_operation(operation.id)
  end

  test "Agent operations store a large nested Jido result" do
    signal = %{"type" => "jido.ai.request", "data" => %{"input" => "Large result"}}
    assert {:ok, operation} = Store.put_operation("operation", "large-result", signal)
    assert {:ok, %{state: :submitted}} = Store.operation_submitted(operation.id)

    entries =
      for index <- 1..250 do
        %{
          "id" => "entry-#{index}",
          "kind" => "ai_message",
          "payload" => %{
            "role" => "assistant",
            "content" => String.duplicate("browser verification ", 20)
          },
          "refs" => %{"request_id" => "request-#{index}", "run_id" => "run-#{index}"}
        }
      end

    result = %{
      "turn_id" => operation.id,
      "status" => "committed",
      "completed_at_ms" => 42,
      "reply" => %{"session_entries" => entries}
    }

    assert {:ok, terminal} = Store.complete_operation(operation.id, result)
    assert terminal.state == :terminal
    assert terminal.result == result
  end

  test "create rejects a raw Agent document before storage effects" do
    assert {:error, {:invalid_derived_agent, :expected_derived_agent}} =
             Store.create(AgentDocuments.greeter("raw", "Raw"))

    assert AshData.count(Agent) == 0
    assert AshData.count(AgentEvent) == 0
  end

  test "create rejects a malformed hand-built DerivedAgent before storage effects" do
    assert {:ok, valid} = Lowerer.lower(AgentDocuments.greeter("valid", "Valid"))

    malformed =
      valid
      |> Map.from_struct()
      |> Map.put(:id, "different")
      |> then(&struct!(DerivedAgent, &1))

    assert {:error, {:invalid_derived_agent, :identity_mismatch}} = Store.create(malformed)

    assert AshData.count(Agent) == 0
    assert AshData.count(AgentEvent) == 0
  end

  test "import rejects raw and malformed values before storage effects" do
    document = AgentDocuments.greeter("raw", "Raw")

    assert {:error, {:invalid_derived_agent, :expected_derived_agent}} =
             Store.import_missing([document])

    valid = derived(document)
    malformed = %{valid | activation: :invalid}

    assert {:error, {:invalid_derived_agent, :invalid_runtime_intent}} =
             Store.import_missing([valid, malformed])

    assert AshData.count(Agent) == 0
    assert AshData.count(AgentEvent) == 0
  end

  test "create rolls back when a step returns an error or raises" do
    agent = derived(AgentDocuments.greeter("rollback", "Rollback"))

    assert {:error, :injected_failure} =
             Store.create(agent,
               on_step: fn
                 :after_event -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert AshData.count(Agent) == 0
    assert AshData.count(AgentEvent) == 0
    assert AshData.count(AgentProvisioning) == 0

    assert_raise RuntimeError, "injected exception", fn ->
      Store.create(agent,
        on_step: fn
          :after_projection -> raise "injected exception"
          _step -> :ok
        end
      )
    end

    assert AshData.count(Agent) == 0
    assert AshData.count(AgentEvent) == 0
    assert AshData.count(AgentProvisioning) == 0
  end

  test "provisioning is an exact idempotent operation separate from Agent events" do
    original = derived(AgentDocuments.greeter("provisioning", "Provisioning"))
    different = derived(AgentDocuments.greeter("provisioning", "Different"))

    assert {:ok, %StoredAgent{provisioning_status: :pending, stream_version: 1}} =
             Store.create(original)

    assert {:ok, %StoredAgent{provisioning_status: :pending, stream_version: 1}} =
             Store.create(original)

    assert {:error, {:agent_provisioning_conflict, "provisioning"}} =
             Store.create(different)

    assert {:ok, %StoredAgent{provisioning_status: :ready, stream_version: 1}} =
             Store.provisioned(original)

    assert {:ok, %StoredAgent{provisioning_status: :ready, stream_version: 1}} =
             Store.provisioned(original)

    assert AshData.count(Agent) == 1
    assert AshData.count(AgentEvent) == 1
    assert AshData.count(AgentProvisioning) == 1
  end

  test "enable is idempotent under concurrent calls" do
    assert {:ok, _agent} = create_ready(derived(AgentDocuments.greeter("race", "Race")))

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
             &match?({:ok, %StoredAgent{enabled: true, stream_version: 2}}, &1)
           )

    assert AshData.count(AgentEvent) == 2

    assert %Agent{enabled: true, stream_version: 2, definition_version: 1} =
             AshData.agent("race")
  end

  test "a failed enable and import leave no partial write" do
    assert {:ok, _agent} = create_ready(derived(AgentDocuments.greeter("saved", "Saved")))

    for failure_step <- [:after_event, :after_projection] do
      assert {:error, :injected_failure} =
               Store.enable("saved",
                 on_step: fn step ->
                   if step == failure_step, do: {:error, :injected_failure}, else: :ok
                 end
               )

      assert %Agent{enabled: false, stream_version: 1, definition_version: 1} =
               AshData.agent("saved")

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

  test "revise, disable, and archive keep event and projection writes atomic" do
    id = "lifecycle"
    original = AgentDocuments.greeter(id, "Original")
    revised_document = Map.put(original, "name", "Revised")
    revised = derived(revised_document)

    assert {:ok, %StoredAgent{stream_version: 1, definition_version: 1}} =
             create_ready(derived(original))

    assert {:error, :injected_failure} =
             Store.revise(revised,
               on_step: fn
                 :after_event -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredAgent{name: "Original", stream_version: 1, definition_version: 1}} =
             Store.get(id)

    assert AshData.count(AgentEvent) == 1

    assert {:ok, %StoredAgent{name: "Revised", stream_version: 2, definition_version: 2}} =
             Store.revise(revised)

    assert {:ok, %StoredAgent{enabled: true, stream_version: 3, definition_version: 2}} =
             Store.enable(id)

    assert {:error, :injected_failure} =
             Store.disable(id,
               on_step: fn
                 :after_projection -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredAgent{enabled: true, stream_version: 3, definition_version: 2}} =
             Store.get(id)

    assert AshData.count(AgentEvent) == 3

    assert {:ok, %StoredAgent{enabled: false, stream_version: 4, definition_version: 2}} =
             Store.disable(id)

    signal = Signal.new!("agent.greet", %{"message" => "archive"}, source: "/tests/archive")

    assert :ok =
             Schedules.schedule_once(
               %{agent_id: id, scope: {Jidoka.Jido, id, nil}, turn_id: "archive"},
               60_000,
               signal
             )

    assert {:ok, [_schedule]} = Schedules.list(id)

    assert {:error, :injected_failure} =
             Store.archive(id,
               on_step: fn
                 :after_schedules -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredAgent{stream_version: 4, definition_version: 2}} = Store.get(id)
    assert AshData.count(AgentEvent) == 4
    assert {:ok, [_schedule]} = Schedules.list(id)
    assert :ok = Store.archive(id)
    assert {:error, :agent_not_found} = Store.get(id)
    assert AshData.count(AgentEvent) == 5
    assert {:ok, []} = Schedules.list(id)
  end

  test "history returns plain definition values and restore is serialized with writers" do
    id = "restore-lock"
    original = AgentDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _agent} = create_ready(derived(original))
    assert {:ok, _agent} = Store.revise(derived(revised), expected_stream_version: 1)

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

    assert {:ok, %StoredAgent{stream_version: 3, definition_version: 3, name: "Original"}} =
             Store.restore(id, 1, derived(original),
               expected_stream_version: 2,
               state_policy: :preserve
             )

    assert {:error, {:agent_definition_not_found, ^id, 99}} =
             Store.restore(id, 99, derived(original),
               expected_stream_version: 3,
               state_policy: :preserve
             )

    assert AshData.count(AgentEvent) == 3
  end

  test "concurrent restores with one stream token produce one ordered head" do
    id = "concurrent-restore"
    original = AgentDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _agent} = create_ready(derived(original))
    assert {:ok, _agent} = Store.revise(derived(revised), expected_stream_version: 1)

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
             &match?({:ok, %StoredAgent{stream_version: 3, definition_version: 3}}, &1)
           ) == 1

    assert Enum.count(
             results,
             &match?({:error, {:agent_stream_version_conflict, ^id, 2, 3}}, &1)
           ) == 1

    assert AshData.count(AgentEvent) == 3
  end

  test "definition completion rolls back and leaves the retryable pending head" do
    id = "completion-failure"
    original = AgentDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _agent} = create_ready(derived(original))

    assert {:ok,
            %StoredAgent{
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
            %StoredAgent{
              stream_version: 2,
              definition_version: 2,
              definition_status: :reset_pending
            }} = Store.get(id)

    assert Enum.map(AshData.events(), & &1.event_type) == [
             "agent.created",
             "agent.revised"
           ]

    assert {:ok, %StoredAgent{stream_version: 3, definition_status: :ready}} =
             Store.definition_prepared(id, 2, expected_stream_version: 2)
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
    task_supervisor = start_supervised!({Task.Supervisor, name: nil})

    assert {:ok, _agent} =
             create_ready(derived(AgentDocuments.greeter("serialize", "Serialize")))

    test_process = self()

    writer =
      Task.Supervisor.async_nolink(task_supervisor, fn ->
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
      Task.Supervisor.async_nolink(task_supervisor, fn ->
        send(test_process, :rebuild_started)
        result = Store.rebuild()
        send(test_process, {:rebuild_finished, result})
        result
      end)

    assert_receive :rebuild_started
    assert Task.yield(rebuild, 0) == nil
    refute_received {:rebuild_finished, _result}
    send(writer.pid, :continue_writer)

    assert {:ok, %StoredAgent{enabled: true, stream_version: 2}} =
             Task.await(writer, 30_000)

    assert {:ok, %{agents: 1, events: 2}} = Task.await(rebuild, 30_000)

    assert {:error, :injected_failure} =
             Store.rebuild(
               on_step: fn
                 :after_projection_delete -> {:error, :injected_failure}
                 _step -> :ok
               end
             )

    assert {:ok, %StoredAgent{enabled: true, stream_version: 2}} = Store.get("serialize")
    assert AshData.count(AgentEvent) == 2
  end

  test "audit reads the projection and events from one maintenance snapshot" do
    task_supervisor = start_supervised!({Task.Supervisor, name: nil})

    assert {:ok, _agent} =
             create_ready(derived(AgentDocuments.greeter("audit-lock", "Audit lock")))

    test_process = self()

    writer =
      Task.Supervisor.async_nolink(task_supervisor, fn ->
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
      Task.Supervisor.async_nolink(task_supervisor, fn ->
        send(test_process, :audit_started)
        result = Store.audit_snapshot()
        send(test_process, {:audit_finished, result})
        result
      end)

    assert_receive :audit_started
    assert Task.yield(audit, 0) == nil
    refute_received {:audit_finished, _result}
    send(writer.pid, :continue_audit_writer)

    assert {:ok, %StoredAgent{enabled: true, stream_version: 2}} =
             Task.await(writer, 30_000)

    assert {:ok, snapshot} = Task.await(audit, 30_000)
    assert [%StoredAgent{enabled: true, stream_version: 2}] = snapshot.agents
    assert [%StoredAgent{enabled: true, stream_version: 2}] = snapshot.replayed
    assert Enum.map(snapshot.events, & &1.subject_version) == [1, 2]
  end

  test "definition commands contain callback failures and invalid arguments" do
    assert_raise RuntimeError, "not contained", fn ->
      Store.with_definition_command("valid", [], fn -> raise "not contained" end)
    end

    assert catch_throw(
             Store.with_definition_command("valid", [], fn -> throw(:not_contained) end)
           ) ==
             :not_contained

    assert {:error, :agent_not_found} =
             Store.with_definition_command("Invalid", [], fn -> :ok end)

    assert {:error, :agent_storage_error} =
             Store.with_definition_command(:invalid, [], fn -> :ok end)
  end

  test "store callbacks must return the explicit step contract" do
    agent = derived(AgentDocuments.greeter("invalid-step", "Invalid Step"))

    assert {:error, {:invalid_store_step_result, :after_event, :invalid}} =
             Store.create(agent,
               on_step: fn
                 :after_event -> :invalid
                 _step -> :ok
               end
             )

    assert AshData.count(Agent) == 0
    assert AshData.count(AgentEvent) == 0
  end

  test "definition changes require a disabled Agent and a supported state policy" do
    id = "definition-guards"
    original = AgentDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _agent} = create_ready(derived(original))

    assert {:error, {:unsupported_agent_state_policy, :unknown}} =
             Store.revise(derived(revised), state_policy: :unknown)

    assert {:ok, _agent} = Store.enable(id)
    assert {:error, :agent_must_be_disabled} = Store.revise(derived(revised))
    assert {:error, :agent_must_be_disabled} = Store.restore(id, 1, derived(original))
    assert {:error, :agent_must_be_disabled} = Store.archive(id)
  end

  test "reset revisions are retryable only for the same pending definition" do
    id = "pending-retry"
    original = AgentDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _agent} = create_ready(derived(original))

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

    assert {:error, :agent_definition_reset_conflict} =
             Store.revise(derived(different),
               expected_stream_version: pending.stream_version,
               state_policy: :reset
             )
  end

  test "restore source validates identity, version, and exact document" do
    id = "restore-source"
    original = AgentDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _agent} = create_ready(derived(original))
    assert {:ok, _agent} = Store.revise(derived(revised))

    assert {:ok, {%StoredAgent{definition_version: 2}, ^original}} =
             Store.restore_source(id, 1)

    assert {:error, {:agent_definition_not_found, ^id, 99}} =
             Store.restore_source(id, 99)

    mismatched = Map.put(original, "description", "Not the stored source")

    assert {:error, :agent_definition_restore_conflict} =
             Store.restore(id, 1, derived(mismatched))
  end

  test "empty and interrupted imports preserve stream rules" do
    assert :ok = Store.import_missing([])

    pending_id = "pending-import"
    original = AgentDocuments.greeter(pending_id, "Pending")
    revised = Map.put(original, "name", "Pending revised")
    assert {:ok, _agent} = create_ready(derived(original))
    assert {:ok, _agent} = Store.revise(derived(revised), state_policy: :reset)

    assert {:error, {:agent_import_failed, ^pending_id, :agent_definition_pending}} =
             Store.import_missing([derived(revised)])

    missing_id = "projection-missing"
    missing = AgentDocuments.greeter(missing_id, "Missing")
    assert {:ok, _agent} = create_ready(derived(missing))
    assert AshData.delete_agents!() == 2

    assert {:error, {:agent_import_failed, ^missing_id, :agent_projection_missing}} =
             Store.import_missing([derived(missing)])
  end

  test "archived retries enforce the optional stream token" do
    id = "archived-retry"

    assert {:ok, _agent} =
             create_ready(derived(AgentDocuments.greeter(id, "Archived")))

    assert :ok = Store.archive(id)

    signal = Signal.new!("agent.greet", %{"message" => "orphan"}, source: "/tests/archive")

    assert :ok =
             Schedules.schedule_once(
               %{agent_id: id, scope: {Jidoka.Jido, id, nil}, turn_id: "orphan"},
               60_000,
               signal
             )

    assert {:ok, [_schedule]} = Schedules.list(id)
    assert :ok = Store.archive(id, expected_stream_version: 1)
    assert {:ok, []} = Schedules.list(id)

    assert {:error, {:agent_stream_version_conflict, ^id, 2, 2}} =
             Store.archive(id, expected_stream_version: 2)
  end

  test "definition history fails closed for a malformed accepted event" do
    id = "malformed-history"

    AshData.create_event!(%{
      subject_type: AgentEvent.subject_type(),
      subject_id: id,
      subject_version: 1,
      event_type: AgentEvent.created_type(),
      event_version: AgentEvent.event_version(),
      data: %{"definition" => %{}, "definition_version" => 2},
      metadata: %{}
    })

    assert {:error, :invalid_agent_definition_history} = Store.definition_history(id)
    assert {:ok, [%{stream_version: 1}]} = Store.event_history(id)
  end

  defp insert_agent(id, enabled) do
    assert {:ok, %StoredAgent{id: ^id}} =
             id
             |> AgentDocuments.greeter(String.capitalize(id))
             |> derived()
             |> create_ready()

    if enabled do
      assert {:ok, %StoredAgent{id: ^id, enabled: true}} = Store.enable(id)
    end
  end

  defp derived(document, opts \\ []) do
    {:ok, agent} = Lowerer.lower(document, opts)
    agent
  end

  defp create_ready(agent, opts \\ []) do
    with {:ok, _pending} <- Store.create(agent, opts), do: Store.provisioned(agent)
  end
end
