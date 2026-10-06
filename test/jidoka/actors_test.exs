defmodule Jidoka.ActorsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors
  alias Jidoka.Runtime
  alias Jidoka.Actors.{Actor, ActorEvent, Lowerer, Store, StoredActor}
  alias JidokaTest.{ActorDocuments, AshData}

  test "create returns the final nested view and does not change Runtime" do
    {_topology_id, opts} = start_runtime("create")
    document = ActorDocuments.greeter("alice", "Alice")

    assert {:ok, actor} = Actors.create(document, opts)
    assert_actor_shape(actor)

    assert %{
             id: "alice",
             name: "Alice",
             description: _,
             source: :data_defined,
             status: :saved,
             stored: %{
               document: ^document,
               stream_version: 1,
               definition_version: 1,
               definition_status: :ready,
               enabled: false,
               activation: :lazy
             },
             derived: %{
               contract: %{
                 "type" => "jidoka.actor.contract",
                 "id" => "alice"
               },
               operations: [
                 %{
                   "kind" => "action",
                   "signal_type" => "actor.greet",
                   "action_id" => "actions/greet/v1",
                   "input_schema" => %{"type" => "object"}
                 }
               ]
             },
             runtime: %{materialized: false, running: false, state: nil, error: nil}
           } = actor

    assert %Actor{
             enabled: false,
             stream_version: 1,
             definition_version: 1,
             definition_status: :ready
           } = AshData.actor("alice")

    assert %ActorEvent{event_type: "actor.created", subject_version: 1} =
             AshData.events() |> List.first()

    assert %{"actors" => 0, "target_revision" => 0} = Runtime.status(opts)
    assert :ok = Actors.reconcile(opts)
    assert %{"actors" => 0, "target_revision" => 0} = Runtime.status(opts)
  end

  test "create stays successful when Runtime observation is unavailable" do
    id = "saved-without-runtime"
    opts = [jido: Jidoka.Jido, topology_id: "missing/" <> Ecto.UUID.generate(), timeout: 10]

    assert {:ok,
            %{
              id: ^id,
              status: :unavailable,
              stored: %{enabled: false},
              runtime: %{
                materialized: false,
                running: false,
                state: nil,
                error: %{"code" => "runtime_unavailable"}
              }
            }} = Actors.create(ActorDocuments.greeter(id, "Saved"), opts)

    assert %Actor{id: ^id, enabled: false, stream_version: 1, definition_version: 1} =
             AshData.actor(id)
  end

  test "revise replaces one disabled definition and rejects an enabled Actor" do
    id = "revised"
    {_topology_id, opts} = start_runtime("revised")
    original = ActorDocuments.greeter(id, "Original")
    revised = original |> Map.put("name", "Revised") |> Map.put("description", "New definition")

    assert {:ok, %{stored: %{stream_version: 1, definition_version: 1}}} =
             Actors.create(original, opts)

    assert {:ok,
            %{
              name: "Revised",
              description: "New definition",
              status: :saved,
              stored: %{
                stream_version: 2,
                definition_version: 2,
                enabled: false,
                document: ^revised
              }
            }} = Actors.revise(id, revised, opts)

    assert [
             %ActorEvent{event_type: "actor.created", subject_version: 1},
             %ActorEvent{event_type: "actor.revised", subject_version: 2}
           ] = AshData.events()

    assert {:ok, %{status: :dormant, stored: %{stream_version: 3, definition_version: 2}}} =
             Actors.enable(id, opts)

    assert {:error, :actor_must_be_disabled} = Actors.revise(id, original, opts)

    assert {:error, {:actor_stream_version_conflict, ^id, 1, 3}} =
             Actors.disable(id, Keyword.put(opts, :expected_stream_version, 1))
  end

  test "definition history and restore create an append-only head and preserve activation" do
    id = "definition-history"
    {_topology_id, opts} = start_runtime("definition-history")
    original = ActorDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, %{stored: %{stream_version: 1}}} = Actors.create(original, opts)

    assert {:ok, %{stored: %{stream_version: 2, definition_version: 2}}} =
             Actors.revise(id, revised, Keyword.put(opts, :expected_stream_version, 1))

    assert {:ok, %{stored: %{stream_version: 3, activation: :eager}}} =
             Actors.set_activation(id, :eager, Keyword.put(opts, :expected_stream_version, 2))

    assert {:ok,
            [
              %{
                definition_version: 1,
                stream_version: 1,
                document: ^original,
                created_at: %DateTime{}
              },
              %{
                definition_version: 2,
                stream_version: 2,
                document: ^revised,
                created_at: %DateTime{},
                state_policy: :preserve
              }
            ]} = Actors.definition_history(id)

    assert {:ok,
            %{
              stored: %{
                stream_version: 4,
                definition_version: 3,
                activation: :eager,
                document: ^original
              }
            }} =
             Actors.restore(
               id,
               1,
               Keyword.merge(opts, expected_stream_version: 3, state_policy: :preserve)
             )

    assert {:ok, history} = Actors.definition_history(id)

    assert %{
             definition_version: 3,
             stream_version: 4,
             document: ^original,
             state_policy: :preserve,
             restored_from_definition_version: 1
           } = List.last(history)

    assert {:ok, events} = Actors.event_history(id)

    assert Enum.map(events, &{&1.stream_version, &1.event_type}) == [
             {1, "actor.created"},
             {2, "actor.revised"},
             {3, "actor.activation_changed"},
             {4, "actor.revised"}
           ]

    assert Enum.all?(events, &match?(%{occurred_at: %DateTime{}, data: %{}, metadata: %{}}, &1))

    assert {:ok, %{stored: %{stream_version: 4, definition_version: 3}}} =
             Actors.restore(
               id,
               3,
               Keyword.merge(opts, expected_stream_version: 4, state_policy: :reset)
             )

    assert {:error, {:actor_stream_version_conflict, ^id, 3, 4}} =
             Actors.restore(
               id,
               3,
               Keyword.merge(opts, expected_stream_version: 3, state_policy: :preserve)
             )

    assert {:error, {:actor_definition_not_found, ^id, 99}} =
             Actors.restore(
               id,
               99,
               Keyword.merge(opts, expected_stream_version: 4, state_policy: :preserve)
             )

    assert AshData.count(ActorEvent) == 4
  end

  test "reset commits pending first and an exact retry completes without another definition" do
    id = "definition-reset"
    {topology_id, opts} = start_runtime("definition-reset")
    original = ActorDocuments.counter(id, "Original", %{"count" => 4})

    revised =
      original
      |> Map.put("name", "Reset")
      |> Map.put("initial_state", %{
        "label" => "Reset",
        "count" => 20,
        "last_change" => 0
      })

    assert {:ok, %{stored: %{stream_version: 2}}} = Actors.create_and_enable(original, opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Actors.call(id, "counter.increment", %{}, opts)

    assert {:ok, %{stored: %{stream_version: 3}}} = Actors.disable(id, opts)

    failed_opts =
      opts
      |> Keyword.put(:expected_stream_version, 3)
      |> Keyword.put(:state_policy, :reset)
      |> Keyword.put(:on_step, fn
        :after_definition_prepare, ^id -> {:error, :injected_after_definition_prepare}
        _step, _actor_id -> :ok
      end)

    assert {:error,
            {:actor_definition_reset_pending,
             %{
               actor: %{
                 stored: %{
                   stream_version: 4,
                   definition_version: 2,
                   definition_status: :reset_pending
                 }
               },
               stream_version: 4,
               reason: :injected_after_definition_prepare
             }}} = Actors.revise(id, revised, failed_opts)

    assert {:error, :actor_definition_pending} = Actors.enable(id, opts)
    assert {:error, :actor_definition_pending} = Actors.set_activation(id, :eager, opts)
    assert {:error, :actor_definition_pending} = Actors.archive(id, opts)

    assert {:error, {:actor_stream_version_required, ^id, 4}} =
             Actors.revise(id, revised, Keyword.put(opts, :state_policy, :reset))

    assert {:error, :actor_definition_reset_conflict} =
             Actors.revise(
               id,
               Map.put(revised, "description", "Different"),
               Keyword.merge(opts, expected_stream_version: 4, state_policy: :reset)
             )

    assert {:ok,
            %{
              stored: %{
                stream_version: 5,
                definition_version: 2,
                definition_status: :ready
              }
            }} =
             Actors.revise(
               id,
               revised,
               Keyword.merge(opts, expected_stream_version: 4, state_policy: :reset)
             )

    assert Enum.map(AshData.events(), & &1.event_type) == [
             "actor.created",
             "actor.enabled",
             "actor.disabled",
             "actor.revised",
             "actor.definition_prepared"
           ]

    assert {:ok, %{stored: %{stream_version: 6}}} = Actors.enable(id, opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 22}}}} =
             Actors.call(id, "counter.increment", %{}, opts)

    assert Jido.Topology.Runtime.whereis_member(Jidoka.Jido, topology_id, id)
  end

  test "historical reset restore clears saved state and retries without duplicate history" do
    id = "historical-reset-restore"
    {_topology_id, opts} = start_runtime("historical-reset-restore")
    original = ActorDocuments.counter(id, "Original", %{"count" => 4})
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _actor} = Actors.create_and_enable(original, opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Actors.call(id, "counter.increment", %{}, opts)

    assert {:ok, %{stored: %{stream_version: 3}}} = Actors.disable(id, opts)

    assert {:ok, %{stored: %{stream_version: 4, definition_version: 2}}} =
             Actors.revise(
               id,
               revised,
               Keyword.merge(opts, expected_stream_version: 3, state_policy: :preserve)
             )

    failed_opts =
      opts
      |> Keyword.put(:expected_stream_version, 4)
      |> Keyword.put(:state_policy, :reset)
      |> Keyword.put(:on_step, fn
        :after_definition_prepare, ^id -> {:error, :injected_after_definition_prepare}
        _step, _actor_id -> :ok
      end)

    assert {:error, {:actor_definition_reset_pending, %{stream_version: 5}}} =
             Actors.restore(id, 1, failed_opts)

    assert {:error, {:actor_stream_version_required, ^id, 5}} =
             Actors.restore(id, 1, Keyword.put(opts, :state_policy, :reset))

    assert {:ok, history} = Actors.definition_history(id)
    assert Enum.map(history, & &1.definition_version) == [1, 2, 3]

    assert %{
             state_policy: :reset,
             restored_from_definition_version: 1
           } = List.last(history)

    assert {:ok,
            %{
              stored: %{
                stream_version: 6,
                definition_version: 3,
                definition_status: :ready,
                document: ^original
              }
            }} =
             Actors.restore(
               id,
               1,
               Keyword.merge(opts, expected_stream_version: 5, state_policy: :reset)
             )

    assert {:ok, history} = Actors.definition_history(id)
    assert Enum.map(history, & &1.definition_version) == [1, 2, 3]

    assert {:ok, %{stored: %{stream_version: 7}}} = Actors.enable(id, opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Actors.call(id, "counter.increment", %{}, opts)
  end

  test "migrate policy is rejected before a definition write" do
    id = "unsupported-migrate"
    {_topology_id, opts} = start_runtime("unsupported-migrate")
    original = ActorDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _actor} = Actors.create(original, opts)

    assert {:error, {:unsupported_actor_state_policy, :migrate}} =
             Actors.revise(id, revised, Keyword.put(opts, :state_policy, :migrate))

    assert AshData.count(ActorEvent) == 1
  end

  test "preserve validation and Runtime failures do not write a definition" do
    id = "preserve-validation"
    {_topology_id, opts} = start_runtime("preserve-validation")
    original = ActorDocuments.counter(id, "Original", %{"count" => 4})

    candidate =
      original
      |> put_in(["schema", "properties", "note"], %{"type" => "string"})
      |> update_in(["schema", "required"], &["note" | &1])
      |> put_in(["initial_state", "note"], "fresh")
      |> Map.put("name", "Candidate")

    assert {:ok, _actor} = Actors.create_and_enable(original, opts)

    assert {:ok, %Jido.Agent{}} =
             Actors.call(id, "counter.increment", %{}, opts)

    assert {:ok, %{stored: %{stream_version: 3}}} = Actors.disable(id, opts)

    assert {:error, {:runtime_unavailable, %Jido.Error.ValidationError{}}} =
             Actors.revise(
               id,
               candidate,
               Keyword.merge(opts, expected_stream_version: 3, state_policy: :preserve)
             )

    assert {:ok, %{stored: %{stream_version: 3, definition_version: 1, document: ^original}}} =
             Actors.get(id, opts)

    assert AshData.count(ActorEvent) == 3

    unavailable_id = "preserve-unavailable"

    unavailable_opts = [
      jido: Jidoka.Jido,
      topology_id: "missing/" <> Ecto.UUID.generate(),
      timeout: 10
    ]

    unavailable_original = ActorDocuments.greeter(unavailable_id, "Original")
    unavailable_candidate = Map.put(unavailable_original, "name", "Candidate")

    assert {:ok, _actor} = Actors.create(unavailable_original, unavailable_opts)

    assert {:error, {:runtime_unavailable, :topology_not_running}} =
             Actors.revise(
               unavailable_id,
               unavailable_candidate,
               Keyword.merge(unavailable_opts,
                 expected_stream_version: 1,
                 state_policy: :preserve
               )
             )

    assert %Actor{stream_version: 1, definition_version: 1} = AshData.actor(unavailable_id)
  end

  test "concurrent exact reset retries serialize before checkpoint preparation" do
    id = "concurrent-reset-retry"
    {_topology_id, opts} = start_runtime("concurrent-reset-retry")
    original = ActorDocuments.counter(id, "Original")
    revised = Map.put(original, "name", "Revised")
    test_process = self()

    assert {:ok, _actor} = Actors.create(original, opts)

    failed_opts =
      opts
      |> Keyword.put(:expected_stream_version, 1)
      |> Keyword.put(:state_policy, :reset)
      |> Keyword.put(:on_step, fn
        :after_definition_prepare, ^id -> {:error, :injected_after_definition_prepare}
        _step, _actor_id -> :ok
      end)

    assert {:error, {:actor_definition_reset_pending, %{stream_version: 2}}} =
             Actors.revise(id, revised, failed_opts)

    retry_opts = Keyword.merge(opts, expected_stream_version: 2, state_policy: :reset)

    first =
      Task.async(fn ->
        Actors.revise(
          id,
          revised,
          Keyword.put(retry_opts, :on_step, fn
            :before_definition_prepare, ^id ->
              send(test_process, {:first_retry_preparing, self()})

              receive do
                :continue_first_retry -> :ok
              end

            _step, _actor_id ->
              :ok
          end)
        )
      end)

    assert_receive {:first_retry_preparing, first_pid}, 5_000
    assert first.pid == first_pid

    second =
      Task.async(fn ->
        send(test_process, :second_retry_started)

        Actors.revise(
          id,
          revised,
          Keyword.put(retry_opts, :on_step, fn
            :before_definition_prepare, ^id ->
              send(test_process, :second_retry_preparing)
              :ok

            _step, _actor_id ->
              :ok
          end)
        )
      end)

    assert_receive :second_retry_started, 5_000
    refute_receive :second_retry_preparing, 100

    send(first.pid, :continue_first_retry)

    assert {:ok,
            %{
              stored: %{
                stream_version: 3,
                definition_version: 2,
                definition_status: :ready
              }
            }} = Task.await(first, 30_000)

    assert {:error, {:actor_stream_version_conflict, ^id, 2, 3}} =
             Task.await(second, 30_000)

    refute_receive :second_retry_preparing, 0

    assert Enum.map(AshData.events(), & &1.event_type) == [
             "actor.created",
             "actor.revised",
             "actor.definition_prepared"
           ]
  end

  test "the facade delegates option-bearing definition commands" do
    id = "facade-definition"
    {_topology_id, opts} = start_runtime("facade-definition")
    original = ActorDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, %{stored: %{stream_version: 1}}} = Jidoka.create_actor(original, opts)

    assert {:ok, %{stored: %{stream_version: 2, activation: :eager}}} =
             Jidoka.set_actor_activation(
               id,
               :eager,
               Keyword.put(opts, :expected_stream_version, 1)
             )

    assert {:ok, %{stored: %{stream_version: 3, definition_version: 2}}} =
             Jidoka.revise_actor(
               id,
               revised,
               Keyword.merge(opts, expected_stream_version: 2, state_policy: :preserve)
             )

    assert {:ok, [%{definition_version: 1}, %{definition_version: 2}]} =
             Jidoka.actor_definition_history(id)

    assert {:ok, %{stored: %{stream_version: 4, definition_version: 3, activation: :eager}}} =
             Jidoka.restore_actor(
               id,
               1,
               Keyword.merge(opts, expected_stream_version: 3, state_policy: :preserve)
             )
  end

  test "disable removes the runtime member and enable restores its checkpoint" do
    id = "disable-enable"
    {_topology_id, opts} = start_runtime("disable-enable")
    document = ActorDocuments.counter(id, "Counter", %{"count" => 4})

    assert {:ok, %{status: :dormant}} = Actors.create_and_enable(document, opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Actors.call(id, "counter.increment", %{}, opts)

    assert {:ok,
            %{
              status: :saved,
              stored: %{enabled: false, stream_version: 3, definition_version: 1},
              runtime: %{materialized: false, running: false, state: nil, error: nil}
            }} = Actors.disable(id, opts)

    assert {:ok,
            %{
              status: :dormant,
              stored: %{enabled: true, stream_version: 4, definition_version: 1}
            }} =
             Actors.enable(id, opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 8}}}} =
             Actors.call(id, "counter.increment", %{}, opts)

    assert Enum.map(AshData.events(), & &1.event_type) == [
             "actor.created",
             "actor.enabled",
             "actor.disabled",
             "actor.enabled"
           ]
  end

  test "archive removes one disabled projection and keeps its event history" do
    id = "archived"
    {_topology_id, opts} = start_runtime("archived")
    document = ActorDocuments.greeter(id, "Archived")

    assert {:ok, _actor} = Actors.create(document, opts)
    assert :ok = Actors.archive(id, opts)
    assert :ok = Actors.archive(id, opts)
    assert {:error, :actor_not_found} = Actors.get(id, opts)
    assert {:ok, []} = Actors.list(opts)

    assert Enum.map(AshData.events(), & &1.event_type) == ["actor.created", "actor.archived"]
    assert {:ok, %{actors: 0, events: 2}} = Actors.rebuild_projection()
    assert {:error, :actor_not_found} = Actors.get(id, opts)
  end

  test "archive retries Runtime cleanup without a second event" do
    id = "archive-retry"
    {_topology_id, opts} = start_runtime("archive-retry")
    document = ActorDocuments.greeter(id, "Archive retry")

    assert :ok = Runtime.reconcile([enabled_actor(document)], opts)
    assert {:ok, %{status: :unavailable}} = Actors.create(document, opts)

    failed_opts =
      Keyword.put(opts, :on_step, fn
        :before_member_remove, ^id -> {:error, :injected_before_remove}
        _step, _actor_id -> :ok
      end)

    assert {:error, {:actor_archived_but_still_materialized, ^id, :injected_before_remove}} =
             Actors.archive(id, failed_opts)

    assert {:error, :actor_not_found} = Actors.get(id, opts)
    assert %{"actors" => 1} = Runtime.status(opts)

    assert :ok = Actors.archive(id, opts)
    assert %{"actors" => 0} = Runtime.status(opts)

    assert Enum.map(AshData.events(), & &1.event_type) == ["actor.created", "actor.archived"]
  end

  test "enable commits intent, returns pending after failure, and recovers without another event" do
    id = "pending"
    {_topology_id, opts} = start_runtime("pending")
    assert {:ok, %{status: :saved}} = Actors.create(ActorDocuments.greeter(id, "Pending"), opts)

    failed_opts =
      Keyword.put(opts, :on_step, fn
        :before_member_add, ^id -> {:error, :injected_before_add}
        _step, _actor_id -> :ok
      end)

    assert {:error, {:actor_enabled_but_not_materialized, ^id, :injected_before_add}} =
             Actors.enable(id, failed_opts)

    assert {:ok,
            %{
              id: ^id,
              status: :pending,
              stored: %{enabled: true, stream_version: 2, definition_version: 1},
              runtime: %{materialized: false, running: false, state: nil, error: nil}
            }} = Actors.get(id, opts)

    assert AshData.count(ActorEvent) == 2
    assert :ok = Actors.reconcile(opts)
    assert {:ok, %{status: :dormant}} = Actors.get(id, opts)
    assert AshData.count(ActorEvent) == 2
  end

  test "opposite lifecycle commands serialize durable intent and Runtime" do
    id = "serialized-lifecycle"
    {_topology_id, opts} = start_runtime("serialized-lifecycle")
    test_process = self()

    assert {:ok, _actor} = Actors.create(ActorDocuments.greeter(id, "Serialized"), opts)

    enable =
      Task.async(fn ->
        Actors.enable(
          id,
          Keyword.put(opts, :on_step, fn
            :before_member_add, ^id ->
              send(test_process, {:enable_waiting, self()})

              receive do
                :continue_enable -> :ok
              end

            _step, _actor_id ->
              :ok
          end)
        )
      end)

    assert_receive {:enable_waiting, enable_process}, 1_000
    disable = Task.async(fn -> Actors.disable(id, opts) end)
    disable_ref = disable.ref
    refute_receive {^disable_ref, _result}, 50

    send(enable_process, :continue_enable)
    assert {:ok, %{stored: %{enabled: true}}} = Task.await(enable, 5_000)

    assert {:ok, %{stored: %{enabled: false}, runtime: %{materialized: false}}} =
             Task.await(disable, 5_000)

    assert {:ok, %{stored: %{enabled: false}, runtime: %{materialized: false}}} =
             Actors.get(id, opts)
  end

  test "create and enable does not double-wrap a partial Runtime failure" do
    id = "saved-not-materialized"
    opts = [jido: Jidoka.Jido, topology_id: "missing/" <> Ecto.UUID.generate(), timeout: 10]

    assert {:error,
            {:actor_enabled_but_not_materialized, ^id,
             {:runtime_unavailable, :topology_not_running}}} =
             Actors.create_and_enable(ActorDocuments.greeter(id, "Saved"), opts)

    assert %Actor{id: ^id, enabled: true, stream_version: 2, definition_version: 1} =
             AshData.actor(id)

    assert AshData.count(ActorEvent) == 2
  end

  test "dormant and running statuses use fresh Runtime observations" do
    {_topology_id, opts} = start_runtime("statuses")

    assert {:ok, %{id: "lazy", status: :dormant, runtime: %{running: false}}} =
             Actors.create_and_enable(ActorDocuments.greeter("lazy", "Lazy"), opts)

    eager_opts = Keyword.put(opts, :activation, :eager)

    assert {:ok,
            %{
              id: "eager",
              status: :running,
              stored: %{enabled: true, activation: :eager},
              runtime: %{materialized: true, running: true, state: %{"greetings" => 0}}
            }} = Actors.create_and_enable(ActorDocuments.greeter("eager", "Eager"), eager_opts)

    assert {:ok, actors} = Actors.list(opts)
    assert Enum.map(actors, &{&1.id, &1.status}) == [{"eager", :running}, {"lazy", :dormant}]
  end

  test "a disabled Actor with an exact target member is unavailable" do
    {_topology_id, opts} = start_runtime("disabled-member")
    document = ActorDocuments.greeter("alice", "Alice")

    assert :ok = Runtime.reconcile([enabled_actor(document)], opts)

    assert {:ok,
            %{
              status: :unavailable,
              stored: %{enabled: false},
              runtime: %{
                materialized: true,
                error: %{"code" => "actor_disabled_member"}
              }
            }} = Actors.create(document, opts)
  end

  test "definition conflicts are normalized in the joined view" do
    id = "conflict"
    {_topology_id, opts} = start_runtime("conflict")
    current = ActorDocuments.greeter(id, "Current")
    stale = Map.put(current, "description", "Stale")

    assert :ok = Runtime.reconcile([enabled_actor(stale)], opts)

    assert {:ok, %{status: :unavailable, stored: %{enabled: false}}} =
             Actors.create(current, opts)

    assert {:error, {:actor_enabled_but_not_materialized, ^id, {:actor_definition_conflict, ^id}}} =
             Actors.enable(id, opts)

    assert {:ok,
            %{
              status: :unavailable,
              stored: %{enabled: true},
              runtime: %{error: %{"code" => "actor_definition_conflict"}}
            }} = Actors.get(id, opts)
  end

  test "calls do not reconcile a pending Actor" do
    id = "pending-call"

    missing_opts = [
      jido: Jidoka.Jido,
      topology_id: "missing/" <> Ecto.UUID.generate(),
      timeout: 10
    ]

    assert {:ok, _actor} = Actors.create(ActorDocuments.greeter(id, "Pending"), missing_opts)

    assert {:error, {:actor_enabled_but_not_materialized, ^id, _reason}} =
             Actors.enable(id, missing_opts)

    {_topology_id, opts} = start_runtime("pending-call")

    assert {:error, {:actor_pending, ^id}} =
             Actors.call(id, "actor.greet", %{"message" => "Hello"}, opts)

    assert %{"actors" => 0, "target_revision" => 0} = Runtime.status(opts)
  end

  test "calls fail closed while definition preparation is pending" do
    id = "definition-pending-call"
    {_topology_id, opts} = start_runtime("definition-pending-call")
    original = ActorDocuments.greeter(id, "Original")
    revised = Map.put(original, "name", "Revised")

    assert {:ok, _actor} = Actors.create(original, opts)
    assert {:ok, lowered} = Lowerer.lower(revised)

    assert {:ok, %StoredActor{definition_status: :reset_pending}} =
             Store.revise(lowered, state_policy: :reset)

    assert {:ok, %{stored: %{definition_status: :reset_pending}}} = Actors.get(id, opts)

    assert {:error, :actor_definition_pending} =
             Actors.call(id, "actor.greet", %{"message" => "Hello"}, opts)
  end

  test "a lazy call restores its checkpoint and stored initial state does not change" do
    {topology_id, opts} = start_runtime("checkpoint")
    document = ActorDocuments.counter("counter", "Counter", %{"count" => 4})

    assert {:ok, %{status: :dormant}} = Actors.create_and_enable(document, opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 6}}}} =
             Actors.call("counter", "counter.increment", %{}, opts)

    assert {:ok, %{runtime: %{state: %{"count" => 6}}}} = Actors.get("counter", opts)
    assert {:ok, [%{id: "counter", runtime: %{state: %{"count" => 6}}}]} = Actors.list(opts)
    assert AshData.actor("counter").initial_state["count"] == 4

    stop_supervised!({Jido.Topology.Runtime, topology_id})
    start_topology(topology_id)
    assert :ok = Actors.reconcile(opts)
    assert {:ok, %{status: :dormant}} = Actors.get("counter", opts)

    assert {:ok, %Jido.Agent{state: %{data: %{"count" => 8}}}} =
             Actors.call("counter", "counter.increment", %{}, opts)

    assert {:ok, %{runtime: %{state: %{"count" => 8}}}} = Actors.get("counter", opts)
    assert AshData.actor("counter").initial_state["count"] == 4
  end

  test "list and get return unavailable views after Runtime exits" do
    {topology_id, opts} = start_runtime("runtime-exit")

    assert {:ok, _actor} =
             Actors.create_and_enable(ActorDocuments.greeter("alice", "Alice"), opts)

    stop_supervised!({Jido.Topology.Runtime, topology_id})

    assert {:ok, %{status: :unavailable, runtime: %{error: %{"code" => "runtime_unavailable"}}}} =
             Actors.get("alice", opts)

    assert {:ok,
            [
              %{
                id: "alice",
                status: :unavailable,
                runtime: %{error: %{"code" => "runtime_unavailable"}}
              }
            ]} =
             Actors.list(opts)
  end

  test "invalid definitions do not write a row or change Runtime" do
    {_topology_id, opts} = start_runtime("invalid")

    document =
      "unsafe"
      |> ActorDocuments.greeter("Unsafe")
      |> put_in(["routes", Access.at(0), "action_id"], "actions/missing/v1")

    assert {:error, _reason} = Actors.create(document, opts)
    refute AshData.actor("unsafe")
    assert AshData.count(ActorEvent) == 0
    assert %{"target_revision" => 0, "actors" => 0} = Runtime.status(opts)
  end

  test "the facade keeps only final names and delegates status directly to Runtime" do
    Code.ensure_loaded!(Jidoka)

    assert function_exported?(Jidoka, :create_actor, 1)
    assert function_exported?(Jidoka, :create_and_enable_actor, 1)
    assert function_exported?(Jidoka, :revise_actor, 2)
    assert function_exported?(Jidoka, :revise_actor, 3)
    assert function_exported?(Jidoka, :actor_definition_history, 1)
    assert function_exported?(Jidoka, :actor_event_history, 1)
    assert function_exported?(Jidoka, :restore_actor, 2)
    assert function_exported?(Jidoka, :restore_actor, 3)
    assert function_exported?(Jidoka, :set_actor_activation, 2)
    assert function_exported?(Jidoka, :set_actor_activation, 3)
    assert function_exported?(Jidoka, :enable_actor, 1)
    assert function_exported?(Jidoka, :enable_actor, 2)
    assert function_exported?(Jidoka, :disable_actor, 1)
    assert function_exported?(Jidoka, :disable_actor, 2)
    assert function_exported?(Jidoka, :hibernate_actor, 1)
    assert function_exported?(Jidoka, :hibernate_actor, 2)
    assert function_exported?(Jidoka, :thaw_actor, 1)
    assert function_exported?(Jidoka, :thaw_actor, 2)
    assert function_exported?(Jidoka, :archive_actor, 1)
    assert function_exported?(Jidoka, :archive_actor, 2)
    assert function_exported?(Jidoka, :list_actors, 0)
    assert function_exported?(Jidoka, :get_actor, 1)
    assert function_exported?(Jidoka, :rebuild_actor_projection, 0)
    assert function_exported?(Jidoka, :actions, 0)
    assert function_exported?(Jidoka, :test_action, 3)
    assert function_exported?(Jidoka, :system_health, 0)
    assert function_exported?(Jidoka, :call, 4)
    assert function_exported?(Jidoka, :status, 0)
    assert %{"actors" => actors} = status = Jidoka.status()
    assert is_integer(actors)
    refute Map.has_key?(status, "agents")
    refute Map.has_key?(status, :agents)
    assert status == Runtime.status([])
  end

  test "external Actor IDs stay validated strings" do
    assert {:error, %Jido.Error.ValidationError{}} =
             Actors.create(ActorDocuments.greeter("Not Valid", "Unsafe"),
               jido: Jidoka.Jido,
               topology_id: "unused"
             )
  end

  defp start_runtime(label) do
    topology_id = label <> "/" <> Ecto.UUID.generate()
    start_topology(topology_id)
    {topology_id, [jido: Jidoka.Jido, topology_id: topology_id]}
  end

  defp start_topology(topology_id) do
    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy})
  end

  defp enabled_actor(document) do
    {:ok, lowered} = Lowerer.lower(document)
    stored = StoredActor.from_document(lowered.document, :lazy, DateTime.utc_now())
    {:ok, actor} = Lowerer.lower(%{stored | enabled: true})
    actor
  end

  defp assert_actor_shape(actor) do
    assert Enum.sort(Map.keys(actor)) ==
             Enum.sort([:id, :name, :description, :source, :status, :stored, :derived, :runtime])

    assert Enum.sort(Map.keys(actor.stored)) == [
             :activation,
             :definition_status,
             :definition_version,
             :document,
             :enabled,
             :stream_version
           ]

    assert Enum.sort(Map.keys(actor.derived)) == [:contract, :operations]

    assert Enum.sort(Map.keys(actor.runtime)) == [
             :error,
             :lifecycle,
             :materialized,
             :running,
             :state
           ]
  end
end
