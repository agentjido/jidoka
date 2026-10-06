defmodule Jidoka.Actors.ReplayTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors.{Actor, ActorEvent, Store, StoredActor}
  alias JidokaTest.{ActorDocuments, AshData}

  test "save appends a definition event and updates the projection atomically" do
    document = ActorDocuments.greeter("alice", "Alice")

    assert {:ok, %StoredActor{id: "alice", enabled: false, version: 1}} =
             Store.save(document)

    assert %Actor{id: "alice", version: 1} = AshData.actor("alice")

    assert %ActorEvent{
             subject_type: "actor",
             subject_id: "alice",
             subject_version: 1,
             event_type: "actor.created",
             event_version: 1,
             data: %{
               "definition" => ^document,
               "enabled" => false,
               "activation" => "lazy"
             },
             metadata: %{}
           } = AshData.events() |> List.first()
  end

  test "start appends a second event and changes desired deployment state" do
    assert {:ok, _actor} = Store.save(ActorDocuments.greeter("alice", "Alice"))
    assert {:ok, %StoredActor{enabled: true, version: 2}} = Store.start("alice")

    assert [
             %ActorEvent{event_type: "actor.created", subject_version: 1},
             %ActorEvent{
               event_type: "actor.enabled",
               subject_version: 2,
               data: %{"enabled" => true}
             }
           ] = AshData.events()

    assert {:ok, %StoredActor{enabled: true, version: 2}} = Store.start("alice")
    assert AshData.count(ActorEvent) == 2
  end

  test "invalid save writes neither an event nor a projection" do
    invalid =
      "unsafe"
      |> ActorDocuments.greeter("Unsafe")
      |> put_in(["routes", Access.at(0), "action_id"], "actions/unknown/v1")

    assert {:error, _reason} = Store.save(invalid)
    assert AshData.count(Actor) == 0
    assert AshData.count(ActorEvent) == 0
  end

  test "replay rebuilds definitions and deployment state" do
    assert {:ok, _alice} = Store.save(ActorDocuments.greeter("alice", "Alice"))
    assert {:ok, _bob} = Store.save(ActorDocuments.counter("bob", "Bob"))
    assert {:ok, _bob} = Store.start("bob")

    assert AshData.delete_actors!() == 2
    assert AshData.count(ActorEvent) == 3

    assert {:ok, %{actors: 2, events: 3}} = Store.rebuild()

    assert [
             %Actor{id: "alice", enabled: false, version: 1},
             %Actor{id: "bob", enabled: true, version: 2}
           ] = AshData.actors()
  end

  test "an unsupported event leaves the existing projection unchanged" do
    assert {:ok, alice} = Store.save(ActorDocuments.greeter("alice", "Alice"))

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
end
