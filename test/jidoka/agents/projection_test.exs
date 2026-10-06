defmodule Jidoka.Agents.ProjectionTest do
  use Jidoka.DataCase, async: false

  alias Jidoka.Agents.{Agent, AgentEvent, Projection, Store, StoredAgent}
  alias JidokaTest.{AgentDocuments, AshData}

  test "save appends a definition event and updates the projection atomically" do
    document = AgentDocuments.greeter("alice", "Alice")

    assert {:ok, %StoredAgent{id: "alice", enabled: false, version: 1}} =
             Projection.save(document)

    assert %Agent{id: "alice", version: 1} = AshData.agent("alice")

    assert %AgentEvent{
             subject_type: "agent",
             subject_id: "alice",
             subject_version: 1,
             event_type: "agent.created",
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
    assert {:ok, _agent} = Projection.save(AgentDocuments.greeter("alice", "Alice"))
    assert {:ok, %StoredAgent{enabled: true, version: 2}} = Projection.start("alice")

    assert [
             %AgentEvent{event_type: "agent.created", subject_version: 1},
             %AgentEvent{
               event_type: "agent.started",
               subject_version: 2,
               data: %{"enabled" => true}
             }
           ] = AshData.events()

    assert {:ok, %StoredAgent{enabled: true, version: 2}} = Projection.start("alice")
    assert AshData.count(AgentEvent) == 2
  end

  test "invalid save writes neither an event nor a projection" do
    invalid =
      "unsafe"
      |> AgentDocuments.greeter("Unsafe")
      |> put_in(["routes", Access.at(0), "action_id"], "actions/unknown/v1")

    assert {:error, _reason} = Projection.save(invalid)
    assert AshData.count(Agent) == 0
    assert AshData.count(AgentEvent) == 0
  end

  test "replay rebuilds definitions and deployment state" do
    assert {:ok, _alice} = Projection.save(AgentDocuments.greeter("alice", "Alice"))
    assert {:ok, _bob} = Projection.save(AgentDocuments.counter("bob", "Bob"))
    assert {:ok, _bob} = Projection.start("bob")

    assert AshData.delete_agents!() == 2
    assert AshData.count(AgentEvent) == 3

    assert {:ok, %{agents: 2, events: 3}} = Projection.rebuild()

    assert [
             %Agent{id: "alice", enabled: false, version: 1},
             %Agent{id: "bob", enabled: true, version: 2}
           ] = AshData.agents()
  end

  test "an unsupported event leaves the existing projection unchanged" do
    assert {:ok, alice} = Projection.save(AgentDocuments.greeter("alice", "Alice"))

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
             {:unsupported_agent_event, "agent.definition.unknown"}}} = Projection.rebuild()

    assert event_id == invalid_event.id
    assert {:ok, ^alice} = Store.get("alice")
  end
end
