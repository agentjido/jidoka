defmodule Jidoka.Agents.ReplayTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Agents.{Agent, AgentEvent, Lowerer, Replay, Store, StoredAgent}
  alias JidokaTest.{AgentDocuments, AshData}

  test "create appends a definition event and updates the projection atomically" do
    document = AgentDocuments.greeter("alice", "Alice")

    assert {:ok, %StoredAgent{id: "alice", enabled: false} = stored} = create(document)

    assert Map.take(stored, [:stream_version, :definition_version, :definition_status]) == %{
             stream_version: 1,
             definition_version: 1,
             definition_status: :ready
           }

    assert Map.take(AshData.agent("alice"), [
             :stream_version,
             :definition_version,
             :definition_status
           ]) == %{
             stream_version: 1,
             definition_version: 1,
             definition_status: :ready
           }

    assert %AgentEvent{
             subject_type: "agent",
             subject_id: "alice",
             subject_version: 1,
             event_type: "agent.created",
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
    assert {:ok, _agent} = create(AgentDocuments.greeter("alice", "Alice"))

    assert {:ok, %StoredAgent{enabled: true, stream_version: 2, definition_version: 1}} =
             Store.enable("alice")

    assert [
             %AgentEvent{event_type: "agent.created", subject_version: 1},
             %AgentEvent{
               event_type: "agent.enabled",
               subject_version: 2,
               data: %{"enabled" => true}
             }
           ] = AshData.events()

    assert {:ok, %StoredAgent{enabled: true, stream_version: 2, definition_version: 1}} =
             Store.enable("alice")

    assert AshData.count(AgentEvent) == 2
  end

  test "replay applies revision and disable events in order" do
    original = AgentDocuments.greeter("alice", "Alice")
    revised = Map.put(original, "description", "Revised description")

    assert {:ok, _agent} = create(original)
    assert {:ok, lowered} = Lowerer.lower(revised, activation: :eager)

    assert {:ok, %StoredAgent{stream_version: 2, definition_version: 2}} =
             Store.revise(lowered)

    assert {:ok, %StoredAgent{enabled: true, stream_version: 3, definition_version: 2}} =
             Store.enable("alice")

    assert {:ok, %StoredAgent{enabled: false, stream_version: 4, definition_version: 2}} =
             Store.disable("alice")

    assert AshData.delete_agents!() == 1
    assert {:ok, %{agents: 1, events: 4}} = Store.rebuild()

    assert {:ok,
            %StoredAgent{
              description: "Revised description",
              activation: :lazy,
              enabled: false,
              stream_version: 4,
              definition_version: 2,
              definition_status: :ready
            }} = Store.get("alice")
  end

  test "replay keeps archived Agents out of the active projection" do
    assert {:ok, _agent} = create(AgentDocuments.greeter("alice", "Alice"))
    assert :ok = Store.archive("alice")
    assert {:error, :agent_not_found} = Store.get("alice")
    assert {:ok, %{agents: 0, events: 2}} = Store.rebuild()
    assert {:error, :agent_not_found} = Store.get("alice")
  end

  test "invalid create writes neither an event nor a projection" do
    invalid =
      "unsafe"
      |> AgentDocuments.greeter("Unsafe")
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
    assert AshData.count(Agent) == 0
    assert AshData.count(AgentEvent) == 0
  end

  test "replay rebuilds definitions and deployment state" do
    assert {:ok, _alice} = create(AgentDocuments.greeter("alice", "Alice"))
    assert {:ok, _bob} = create(AgentDocuments.counter("bob", "Bob"))
    assert {:ok, _bob} = Store.enable("bob")

    assert AshData.delete_agents!() == 2
    assert AshData.count(AgentEvent) == 3

    assert {:ok, %{agents: 2, events: 3}} = Store.rebuild()

    assert [
             %Agent{
               id: "alice",
               enabled: false,
               stream_version: 1,
               definition_version: 1
             },
             %Agent{id: "bob", enabled: true, stream_version: 2, definition_version: 1}
           ] = AshData.agents()
  end

  test "an unsupported event leaves the existing projection unchanged" do
    assert {:ok, alice} = create(AgentDocuments.greeter("alice", "Alice"))

    invalid_event =
      AshData.create_event!(%{
        subject_type: "agent",
        subject_id: "alice",
        subject_version: 2,
        event_type: "agent.definition.unknown",
        event_version: 1,
        data: %{},
        metadata: %{}
      })

    assert {:error,
            {:invalid_agent_event, event_id,
             {:unsupported_agent_event, "agent.definition.unknown"}}} = Store.rebuild()

    assert event_id == invalid_event.id
    assert {:ok, ^alice} = Store.get("alice")
  end

  test "replay lowers created event data before it rebuilds a projection" do
    document =
      "broken"
      |> AgentDocuments.greeter("Broken")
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
        subject_type: "agent",
        subject_id: "broken",
        subject_version: 1,
        event_type: "agent.created",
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

    assert {:error, {:invalid_agent_event, event_id, _reason}} = Store.rebuild()

    assert event_id == event.id
    refute AshData.agent("broken")
  end

  test "activation and reset preparation change only their owned versions" do
    original = AgentDocuments.greeter("alice", "Alice")
    revised = Map.put(original, "description", "Reset definition")

    assert {:ok, _agent} = create(original)

    assert {:ok,
            %StoredAgent{
              activation: :eager,
              stream_version: 2,
              definition_version: 1,
              definition_status: :ready
            }} = Store.set_activation("alice", :eager, expected_stream_version: 1)

    assert {:ok, lowered} = Lowerer.lower(revised)

    assert {:ok,
            %StoredAgent{
              activation: :eager,
              stream_version: 3,
              definition_version: 2,
              definition_status: :reset_pending
            }} =
             Store.revise(lowered, expected_stream_version: 2, state_policy: :reset)

    assert {:error, :agent_definition_pending} = Store.enable("alice")
    assert {:error, :agent_definition_reset_conflict} = Store.revise(lowered)
    assert {:error, :agent_definition_pending} = Store.set_activation("alice", :lazy)
    assert {:error, :agent_definition_pending} = Store.archive("alice")

    assert {:ok, %StoredAgent{stream_version: 3, definition_status: :reset_pending}} =
             Store.disable("alice")

    assert AshData.delete_agents!() == 1
    assert {:ok, %{agents: 1, events: 3}} = Store.rebuild()

    assert {:ok,
            %StoredAgent{
              stream_version: 3,
              definition_version: 2,
              definition_status: :reset_pending
            }} = Store.get("alice")

    assert {:error, :agent_definition_version_conflict} =
             Store.definition_prepared("alice", 1, expected_stream_version: 3)

    assert {:ok,
            %StoredAgent{
              stream_version: 4,
              definition_version: 2,
              definition_status: :ready
            }} =
             Store.definition_prepared("alice", 2, expected_stream_version: 3)

    assert [
             %AgentEvent{event_type: "agent.created", subject_version: 1},
             %AgentEvent{event_type: "agent.activation_changed", subject_version: 2},
             %AgentEvent{
               event_type: "agent.revised",
               subject_version: 3,
               data: %{
                 "definition_version" => 2,
                 "definition_status" => "reset_pending",
                 "state_policy" => "reset"
               }
             },
             %AgentEvent{
               event_type: "agent.definition_prepared",
               subject_version: 4,
               data: %{"definition_version" => 2, "definition_status" => "ready"}
             }
           ] = AshData.events()

    revised_event = AshData.events() |> Enum.at(2)
    refute Map.has_key?(revised_event.data, "activation")

    assert AshData.delete_agents!() == 1
    assert {:ok, %{agents: 1, events: 4}} = Store.rebuild()

    assert {:ok,
            %StoredAgent{
              stream_version: 4,
              definition_version: 2,
              definition_status: :ready
            }} = Store.get("alice")
  end

  test "replay rejects skipped definition versions" do
    document = AgentDocuments.greeter("alice", "Alice")
    revised = Map.put(document, "name", "Alice revised")

    assert {:ok, _agent} = create(document)

    event =
      AshData.create_event!(%{
        subject_type: "agent",
        subject_id: "alice",
        subject_version: 2,
        event_type: "agent.revised",
        event_version: 1,
        data: %{
          "definition" => revised,
          "definition_version" => 3,
          "definition_status" => "ready",
          "state_policy" => "preserve"
        },
        metadata: %{}
      })

    assert {:error, {:invalid_agent_event, event_id, :invalid_agent_revised_event}} =
             Store.rebuild()

    assert event_id == event.id
  end

  test "replay rejects malformed restore provenance" do
    document = AgentDocuments.greeter("alice", "Alice")
    revised = Map.put(document, "name", "Alice revised")

    assert {:ok, _agent} = create(document)

    event =
      AshData.create_event!(%{
        subject_type: "agent",
        subject_id: "alice",
        subject_version: 2,
        event_type: "agent.revised",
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

    assert {:error, {:invalid_agent_event, event_id, :invalid_agent_definition_provenance}} =
             Store.rebuild()

    assert event_id == event.id
  end

  test "Agent event constants are the stable replay protocol" do
    assert AgentEvent.subject_type() == "agent"
    assert AgentEvent.created_type() == "agent.created"
    assert AgentEvent.revised_type() == "agent.revised"
    assert AgentEvent.enabled_type() == "agent.enabled"
    assert AgentEvent.disabled_type() == "agent.disabled"
    assert AgentEvent.archived_type() == "agent.archived"
    assert AgentEvent.activation_changed_type() == "agent.activation_changed"
    assert AgentEvent.definition_prepared_type() == "agent.definition_prepared"
    assert AgentEvent.event_version() == 1
  end

  test "pure replay rejects invalid lifecycle event sequences" do
    created = created_event("replay-sequence")

    invalid_events = [
      %{created | id: 2, subject_version: 2},
      event(created, 2, AgentEvent.enabled_type(), %{"enabled" => false}),
      event(created, 2, AgentEvent.disabled_type(), %{"enabled" => false}),
      event(created, 2, AgentEvent.archived_type(), %{"archived" => false}),
      event(created, 2, AgentEvent.activation_changed_type(), %{"activation" => "invalid"}),
      event(created, 3, AgentEvent.activation_changed_type(), %{"activation" => "eager"}),
      event(created, 2, AgentEvent.definition_prepared_type(), %{
        "definition_version" => 1,
        "definition_status" => "ready"
      })
    ]

    for invalid <- invalid_events do
      assert {:error, {:invalid_agent_event, invalid_id, _reason}} =
               Replay.replay([created, invalid])

      assert invalid_id == invalid.id
    end

    invalid_created = %{created | id: 20, data: %{}}

    assert {:error, {:invalid_agent_event, 20, :invalid_agent_created_event}} =
             Replay.replay([invalid_created])
  end

  test "pure replay validates revisions, provenance, and archived streams" do
    created = created_event("replay-revision")
    revised_document = Map.put(created.data["definition"], "description", "Revised")

    invalid_transition =
      event(created, 2, AgentEvent.revised_type(), %{
        "definition" => revised_document,
        "definition_version" => 2,
        "definition_status" => "ready",
        "state_policy" => "reset"
      })

    assert {:error, {:invalid_agent_event, _, :invalid_agent_definition_transition}} =
             Replay.replay([created, invalid_transition])

    valid_revision =
      event(created, 2, AgentEvent.revised_type(), %{
        "definition" => revised_document,
        "definition_version" => 2,
        "definition_status" => "ready",
        "state_policy" => "preserve",
        "restored_from_definition_version" => 1
      })

    assert {:ok, [%StoredAgent{definition_version: 2}]} =
             Replay.replay([created, valid_revision])

    archived = event(created, 2, AgentEvent.archived_type(), %{"archived" => true})
    after_archive = event(created, 3, "agent.unknown", %{})

    assert {:error, {:invalid_agent_event, _, :agent_already_archived}} =
             Replay.replay([created, archived, after_archive])

    bad_activation_created = put_in(created.data["activation"], "invalid")

    assert {:error, {:invalid_agent_event, _, :invalid_agent_activation}} =
             Replay.replay([bad_activation_created])
  end

  defp create(document) do
    with {:ok, agent} <- Lowerer.lower(document),
         {:ok, _pending} <- Store.create(agent),
         do: Store.provisioned(agent)
  end

  defp created_event(id) do
    struct!(AgentEvent,
      id: 1,
      subject_type: AgentEvent.subject_type(),
      subject_id: id,
      subject_version: 1,
      event_type: AgentEvent.created_type(),
      event_version: AgentEvent.event_version(),
      data: %{
        "definition" => AgentDocuments.greeter(id, "Replay"),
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
    struct!(AgentEvent,
      id: subject_version,
      subject_type: created.subject_type,
      subject_id: created.subject_id,
      subject_version: subject_version,
      event_type: event_type,
      event_version: AgentEvent.event_version(),
      data: data,
      metadata: %{},
      inserted_at: DateTime.utc_now()
    )
  end
end
