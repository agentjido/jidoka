defmodule Jidoka.Actors.ReplayTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors.{Actor, ActorEvent, Lowerer, Store, StoredActor}
  alias JidokaTest.{ActorDocuments, AshData}

  test "create appends a definition event and updates the projection atomically" do
    document = ActorDocuments.greeter("alice", "Alice")

    assert {:ok, %StoredActor{id: "alice", enabled: false, version: 1}} =
             create(document)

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

  test "enable appends a second event and changes desired deployment state" do
    assert {:ok, _actor} = create(ActorDocuments.greeter("alice", "Alice"))
    assert {:ok, %StoredActor{enabled: true, version: 2}} = Store.enable("alice")

    assert [
             %ActorEvent{event_type: "actor.created", subject_version: 1},
             %ActorEvent{
               event_type: "actor.enabled",
               subject_version: 2,
               data: %{"enabled" => true}
             }
           ] = AshData.events()

    assert {:ok, %StoredActor{enabled: true, version: 2}} = Store.enable("alice")
    assert AshData.count(ActorEvent) == 2
  end

  test "replay applies revision and disable events in order" do
    original = ActorDocuments.greeter("alice", "Alice")
    revised = Map.put(original, "description", "Revised description")

    assert {:ok, _actor} = create(original)
    assert {:ok, lowered} = Lowerer.lower(revised, activation: :eager)
    assert {:ok, %StoredActor{version: 2}} = Store.revise(lowered)
    assert {:ok, %StoredActor{enabled: true, version: 3}} = Store.enable("alice")
    assert {:ok, %StoredActor{enabled: false, version: 4}} = Store.disable("alice")

    assert AshData.delete_actors!() == 1
    assert {:ok, %{actors: 1, events: 4}} = Store.rebuild()

    assert {:ok,
            %StoredActor{
              description: "Revised description",
              activation: :eager,
              enabled: false,
              version: 4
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
      |> put_in(["routes", Access.at(0), "action_id"], "actions/unknown/v1")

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
             %Actor{id: "alice", enabled: false, version: 1},
             %Actor{id: "bob", enabled: true, version: 2}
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
      |> put_in(["routes", Access.at(0), "action_id"], "actions/unknown/v1")

    event =
      AshData.create_event!(%{
        subject_type: "actor",
        subject_id: "broken",
        subject_version: 1,
        event_type: "actor.created",
        event_version: 1,
        data: %{
          "definition" => document,
          "enabled" => false,
          "activation" => "lazy"
        },
        metadata: %{}
      })

    assert {:error, {:invalid_actor_event, event_id, {:unknown_action, "actions/unknown/v1"}}} =
             Store.rebuild()

    assert event_id == event.id
    refute AshData.actor("broken")
  end

  defp create(document) do
    with {:ok, actor} <- Lowerer.lower(document), do: Store.create(actor)
  end
end
