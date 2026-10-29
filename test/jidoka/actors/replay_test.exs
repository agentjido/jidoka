defmodule Jidoka.Actors.ReplayTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors.{Actor, ActorEvent, Lowerer, Replay, Store, StoredActor}
  alias JidokaTest.{ActorDocuments, AshData}

  test "create appends a definition event and updates the projection atomically" do
    document = ActorDocuments.greeter("alice", "Alice")

    assert {:ok, %StoredActor{id: "alice", enabled: false} = stored} = create(document)

    assert Map.take(stored, [:stream_version, :definition_version, :definition_status]) == %{
             stream_version: 1,
             definition_version: 1,
             definition_status: :ready
           }

    assert Map.take(AshData.actor("alice"), [
             :stream_version,
             :definition_version,
             :definition_status
           ]) == %{
             stream_version: 1,
             definition_version: 1,
             definition_status: :ready
           }

    assert %ActorEvent{
             subject_type: "actor",
             subject_id: "alice",
             subject_version: 1,
             event_type: "actor.created",
             event_version: 1,
             data: %{
               "definition" => ^document,
               "definition_version" => 1,
               "definition_status" => "ready",
               "enabled" => false,
               "activation" => "lazy"
             },
             metadata: %{}
           } = AshData.events() |> List.first()
  end

  test "enable appends a second event and changes desired deployment state" do
    assert {:ok, _actor} = create(ActorDocuments.greeter("alice", "Alice"))

    assert {:ok, %StoredActor{enabled: true, stream_version: 2, definition_version: 1}} =
             Store.enable("alice")

    assert [
             %ActorEvent{event_type: "actor.created", subject_version: 1},
             %ActorEvent{
               event_type: "actor.enabled",
               subject_version: 2,
               data: %{"enabled" => true}
             }
           ] = AshData.events()

    assert {:ok, %StoredActor{enabled: true, stream_version: 2, definition_version: 1}} =
             Store.enable("alice")

    assert AshData.count(ActorEvent) == 2
  end

  test "replay applies revision and disable events in order" do
    original = ActorDocuments.greeter("alice", "Alice")
    revised = Map.put(original, "description", "Revised description")

    assert {:ok, _actor} = create(original)
    assert {:ok, lowered} = Lowerer.lower(revised, activation: :eager)

    assert {:ok, %StoredActor{stream_version: 2, definition_version: 2}} =
             Store.revise(lowered)

    assert {:ok, %StoredActor{enabled: true, stream_version: 3, definition_version: 2}} =
             Store.enable("alice")

    assert {:ok, %StoredActor{enabled: false, stream_version: 4, definition_version: 2}} =
             Store.disable("alice")

    assert AshData.delete_actors!() == 1
    assert {:ok, %{actors: 1, events: 4}} = Store.rebuild()

    assert {:ok,
            %StoredActor{
              description: "Revised description",
              activation: :lazy,
              enabled: false,
              stream_version: 4,
              definition_version: 2,
              definition_status: :ready
            }} = Store.get("alice")
  end

  test "replay keeps archived Actors out of the active projection" do
    assert {:ok, _actor} = create(ActorDocuments.greeter("alice", "Alice"))
    assert :ok = Store.archive("alice")
    assert {:error, :actor_not_found} = Store.get("alice")
    assert {:ok, %{actors: 0, events: 2}} = Store.rebuild()
    assert {:error, :actor_not_found} = Store.get("alice")
  end

  test "invalid create writes neither an event nor a projection" do
    invalid =
      "unsafe"
      |> ActorDocuments.greeter("Unsafe")
      |> put_in(
        [
          "definition",
          "definition",
          "routes",
          Access.at(0),
          "handler",
          "target",
          "id"
        ],
        "actions/unknown/v1"
      )

    assert {:error, _reason} = Lowerer.lower(invalid)
    assert AshData.count(Actor) == 0
    assert AshData.count(ActorEvent) == 0
  end

  test "replay rebuilds definitions and deployment state" do
    assert {:ok, _alice} = create(ActorDocuments.greeter("alice", "Alice"))
    assert {:ok, _bob} = create(ActorDocuments.counter("bob", "Bob"))
    assert {:ok, _bob} = Store.enable("bob")

    assert AshData.delete_actors!() == 2
    assert AshData.count(ActorEvent) == 3

    assert {:ok, %{actors: 2, events: 3}} = Store.rebuild()

    assert [
             %Actor{
               id: "alice",
               enabled: false,
               stream_version: 1,
               definition_version: 1
             },
             %Actor{id: "bob", enabled: true, stream_version: 2, definition_version: 1}
           ] = AshData.actors()
  end

  test "an unsupported event leaves the existing projection unchanged" do
    assert {:ok, alice} = create(ActorDocuments.greeter("alice", "Alice"))

    invalid_event =
      AshData.create_event!(%{
        subject_type: "actor",
        subject_id: "alice",
        subject_version: 2,
        event_type: "actor.definition.unknown",
        event_version: 1,
        data: %{},
        metadata: %{}
      })

    assert {:error,
            {:invalid_actor_event, event_id,
             {:unsupported_actor_event, "actor.definition.unknown"}}} = Store.rebuild()

    assert event_id == invalid_event.id
    assert {:ok, ^alice} = Store.get("alice")
  end

  test "replay lowers created event data before it rebuilds a projection" do
    document =
      "broken"
      |> ActorDocuments.greeter("Broken")
      |> put_in(
        [
          "definition",
          "definition",
          "routes",
          Access.at(0),
          "handler",
          "target",
          "id"
        ],
        "actions/unknown/v1"
      )

    event =
      AshData.create_event!(%{
        subject_type: "actor",
        subject_id: "broken",
        subject_version: 1,
        event_type: "actor.created",
        event_version: 1,
        data: %{
          "definition" => document,
          "definition_version" => 1,
          "definition_status" => "ready",
          "enabled" => false,
          "activation" => "lazy"
        },
        metadata: %{}
      })

    assert {:error, {:invalid_actor_event, event_id, _reason}} = Store.rebuild()

    assert event_id == event.id
    refute AshData.actor("broken")
  end

  test "activation and reset preparation change only their owned versions" do
    original = ActorDocuments.greeter("alice", "Alice")
    revised = Map.put(original, "description", "Reset definition")

    assert {:ok, _actor} = create(original)

    assert {:ok,
            %StoredActor{
              activation: :eager,
              stream_version: 2,
              definition_version: 1,
              definition_status: :ready
            }} = Store.set_activation("alice", :eager, expected_stream_version: 1)

    assert {:ok, lowered} = Lowerer.lower(revised)

    assert {:ok,
            %StoredActor{
              activation: :eager,
              stream_version: 3,
              definition_version: 2,
              definition_status: :reset_pending
            }} =
             Store.revise(lowered, expected_stream_version: 2, state_policy: :reset)

    assert {:error, :actor_definition_pending} = Store.enable("alice")
    assert {:error, :actor_definition_reset_conflict} = Store.revise(lowered)
    assert {:error, :actor_definition_pending} = Store.set_activation("alice", :lazy)
    assert {:error, :actor_definition_pending} = Store.archive("alice")

    assert {:ok, %StoredActor{stream_version: 3, definition_status: :reset_pending}} =
             Store.disable("alice")

    assert AshData.delete_actors!() == 1
    assert {:ok, %{actors: 1, events: 3}} = Store.rebuild()

    assert {:ok,
            %StoredActor{
              stream_version: 3,
              definition_version: 2,
              definition_status: :reset_pending
            }} = Store.get("alice")

    assert {:error, :actor_definition_version_conflict} =
             Store.definition_prepared("alice", 1, expected_stream_version: 3)

    assert {:ok,
            %StoredActor{
              stream_version: 4,
              definition_version: 2,
              definition_status: :ready
            }} =
             Store.definition_prepared("alice", 2, expected_stream_version: 3)

    assert [
             %ActorEvent{event_type: "actor.created", subject_version: 1},
             %ActorEvent{event_type: "actor.activation_changed", subject_version: 2},
             %ActorEvent{
               event_type: "actor.revised",
               subject_version: 3,
               data: %{
                 "definition_version" => 2,
                 "definition_status" => "reset_pending",
                 "state_policy" => "reset"
               }
             },
             %ActorEvent{
               event_type: "actor.definition_prepared",
               subject_version: 4,
               data: %{"definition_version" => 2, "definition_status" => "ready"}
             }
           ] = AshData.events()

    revised_event = AshData.events() |> Enum.at(2)
    refute Map.has_key?(revised_event.data, "activation")

    assert AshData.delete_actors!() == 1
    assert {:ok, %{actors: 1, events: 4}} = Store.rebuild()

    assert {:ok,
            %StoredActor{
              stream_version: 4,
              definition_version: 2,
              definition_status: :ready
            }} = Store.get("alice")
  end

  test "replay rejects skipped definition versions" do
    document = ActorDocuments.greeter("alice", "Alice")
    revised = Map.put(document, "name", "Alice revised")

    assert {:ok, _actor} = create(document)

    event =
      AshData.create_event!(%{
        subject_type: "actor",
        subject_id: "alice",
        subject_version: 2,
        event_type: "actor.revised",
        event_version: 1,
        data: %{
          "definition" => revised,
          "definition_version" => 3,
          "definition_status" => "ready",
          "state_policy" => "preserve"
        },
        metadata: %{}
      })

    assert {:error, {:invalid_actor_event, event_id, :invalid_actor_revised_event}} =
             Store.rebuild()

    assert event_id == event.id
  end

  test "replay rejects malformed restore provenance" do
    document = ActorDocuments.greeter("alice", "Alice")
    revised = Map.put(document, "name", "Alice revised")

    assert {:ok, _actor} = create(document)

    event =
      AshData.create_event!(%{
        subject_type: "actor",
        subject_id: "alice",
        subject_version: 2,
        event_type: "actor.revised",
        event_version: 1,
        data: %{
          "definition" => revised,
          "definition_version" => 2,
          "definition_status" => "ready",
          "state_policy" => "preserve",
          "restored_from_definition_version" => 2
        },
        metadata: %{}
      })

    assert {:error, {:invalid_actor_event, event_id, :invalid_actor_definition_provenance}} =
             Store.rebuild()

    assert event_id == event.id
  end

  test "Actor event constants are the stable replay protocol" do
    assert ActorEvent.subject_type() == "actor"
    assert ActorEvent.created_type() == "actor.created"
    assert ActorEvent.revised_type() == "actor.revised"
    assert ActorEvent.enabled_type() == "actor.enabled"
    assert ActorEvent.disabled_type() == "actor.disabled"
    assert ActorEvent.archived_type() == "actor.archived"
    assert ActorEvent.activation_changed_type() == "actor.activation_changed"
    assert ActorEvent.definition_prepared_type() == "actor.definition_prepared"
    assert ActorEvent.event_version() == 1
  end

  test "pure replay rejects invalid lifecycle event sequences" do
    created = created_event("replay-sequence")

    invalid_events = [
      %{created | id: 2, subject_version: 2},
      event(created, 2, ActorEvent.enabled_type(), %{"enabled" => false}),
      event(created, 2, ActorEvent.disabled_type(), %{"enabled" => false}),
      event(created, 2, ActorEvent.archived_type(), %{"archived" => false}),
      event(created, 2, ActorEvent.activation_changed_type(), %{"activation" => "invalid"}),
      event(created, 3, ActorEvent.activation_changed_type(), %{"activation" => "eager"}),
      event(created, 2, ActorEvent.definition_prepared_type(), %{
        "definition_version" => 1,
        "definition_status" => "ready"
      })
    ]

    for invalid <- invalid_events do
      assert {:error, {:invalid_actor_event, invalid_id, _reason}} =
               Replay.replay([created, invalid])

      assert invalid_id == invalid.id
    end

    invalid_created = %{created | id: 20, data: %{}}

    assert {:error, {:invalid_actor_event, 20, :invalid_actor_created_event}} =
             Replay.replay([invalid_created])
  end

  test "pure replay validates revisions, provenance, and archived streams" do
    created = created_event("replay-revision")
    revised_document = Map.put(created.data["definition"], "description", "Revised")

    invalid_transition =
      event(created, 2, ActorEvent.revised_type(), %{
        "definition" => revised_document,
        "definition_version" => 2,
        "definition_status" => "ready",
        "state_policy" => "reset"
      })

    assert {:error, {:invalid_actor_event, _, :invalid_actor_definition_transition}} =
             Replay.replay([created, invalid_transition])

    valid_revision =
      event(created, 2, ActorEvent.revised_type(), %{
        "definition" => revised_document,
        "definition_version" => 2,
        "definition_status" => "ready",
        "state_policy" => "preserve",
        "restored_from_definition_version" => 1
      })

    assert {:ok, [%StoredActor{definition_version: 2}]} =
             Replay.replay([created, valid_revision])

    archived = event(created, 2, ActorEvent.archived_type(), %{"archived" => true})
    after_archive = event(created, 3, "actor.unknown", %{})

    assert {:error, {:invalid_actor_event, _, :actor_already_archived}} =
             Replay.replay([created, archived, after_archive])

    bad_activation_created = put_in(created.data["activation"], "invalid")

    assert {:error, {:invalid_actor_event, _, :invalid_actor_activation}} =
             Replay.replay([bad_activation_created])
  end

  defp create(document) do
    with {:ok, actor} <- Lowerer.lower(document), do: Store.create(actor)
  end

  defp created_event(id) do
    struct!(ActorEvent,
      id: 1,
      subject_type: ActorEvent.subject_type(),
      subject_id: id,
      subject_version: 1,
      event_type: ActorEvent.created_type(),
      event_version: ActorEvent.event_version(),
      data: %{
        "definition" => ActorDocuments.greeter(id, "Replay"),
        "definition_version" => 1,
        "definition_status" => "ready",
        "enabled" => false,
        "activation" => "lazy"
      },
      metadata: %{},
      inserted_at: DateTime.utc_now()
    )
  end

  defp event(created, subject_version, event_type, data) do
    struct!(ActorEvent,
      id: subject_version,
      subject_type: created.subject_type,
      subject_id: created.subject_id,
      subject_version: subject_version,
      event_type: event_type,
      event_version: ActorEvent.event_version(),
      data: data,
      metadata: %{},
      inserted_at: DateTime.utc_now()
    )
  end
end
