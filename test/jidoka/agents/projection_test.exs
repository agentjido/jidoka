defmodule Jidoka.Agents.ProjectionTest do
  use Jidoka.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Jidoka.Agents.{Projection, Store, StoredAgent}
  alias Jidoka.Agents.Legacy.{Agent, AgentEvent}
  alias JidokaTest.AgentDocuments

  test "save appends a definition event and updates the projection atomically" do
    document = AgentDocuments.greeter("alice", "Alice")

    assert {:ok, %StoredAgent{id: "alice", enabled: false, version: 1}} =
             Projection.save(document)

    assert %Agent{id: "alice", version: 1} = Repo.get(Agent, "alice")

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
           } = Repo.one(AgentEvent)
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
           ] = Repo.all(from event in AgentEvent, order_by: event.subject_version)

    assert {:ok, %StoredAgent{enabled: true, version: 2}} = Projection.start("alice")
    assert Repo.aggregate(AgentEvent, :count) == 2
  end

  test "invalid save writes neither an event nor a projection" do
    invalid =
      "unsafe"
      |> AgentDocuments.greeter("Unsafe")
      |> put_in(["routes", Access.at(0), "action_id"], "actions/unknown/v1")

    assert {:error, _reason} = Projection.save(invalid)
    assert Repo.aggregate(Agent, :count) == 0
    assert Repo.aggregate(AgentEvent, :count) == 0
  end

  test "replay rebuilds definitions and deployment state" do
    assert {:ok, _alice} = Projection.save(AgentDocuments.greeter("alice", "Alice"))
    assert {:ok, _bob} = Projection.save(AgentDocuments.counter("bob", "Bob"))
    assert {:ok, _bob} = Projection.start("bob")

    assert {2, nil} = Repo.delete_all(Agent)
    assert Repo.aggregate(AgentEvent, :count) == 3

    assert {:ok, %{agents: 2, events: 3}} = Projection.rebuild()

    assert [
             %Agent{id: "alice", enabled: false, version: 1},
             %Agent{id: "bob", enabled: true, version: 2}
           ] = Repo.all(from agent in Agent, order_by: agent.id)
  end

  test "an unsupported event leaves the existing projection unchanged" do
    assert {:ok, alice} = Projection.save(AgentDocuments.greeter("alice", "Alice"))

    invalid_event =
      %{
        subject_type: "agent",
        subject_id: "alice",
        subject_version: 2,
        event_type: "agent.definition.unknown",
        event_version: 1,
        data: %{},
        metadata: %{}
      }
      |> AgentEvent.changeset()
      |> Repo.insert!()

    assert {:error,
            {:invalid_agent_event, event_id,
             {:unsupported_agent_event, "agent.definition.unknown"}}} = Projection.rebuild()

    assert event_id == invalid_event.id
    assert {:ok, ^alice} = Store.get("alice")
  end
end
