defmodule Jidoka.AgentLibraryTest do
  use Jidoka.DataCase, async: false

  alias Jido.Topology.Runtime
  alias Jidoka.{AgentLibrary, AgentView, Capabilities}

  test "a data-defined greeter survives a topology runtime restart" do
    topology_id = "test/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}
    opts = [jido: Jidoka.Jido, topology_id: topology_id]

    start_supervised!(child)

    assert {:ok,
            %AgentView{
              id: "alice",
              name: "Alice",
              source: :data_defined,
              status: :dormant
            }} =
             AgentLibrary.create(Capabilities.greeter_request("alice", "Alice"), opts)

    assert %{active_members: 0, dormant_members: 2, target_revision: 1} =
             Runtime.status(Jidoka.Jido, topology_id)

    assert {:ok,
            %{
              state: %{
                label: "Alice",
                greetings: 1,
                last_message: "Before restart",
                last_response: "Hello from Alice! You said: Before restart"
              }
            }} = AgentLibrary.call("alice", "agent.greet", %{"message" => "Before restart"}, opts)

    stop_supervised!({Runtime, topology_id})
    start_supervised!(child)

    assert {:ok, [%AgentView{id: "alice", name: "Alice", status: :dormant}]} =
             AgentLibrary.list(opts)

    assert {:ok,
            %{
              state: %{
                label: "Alice",
                greetings: 2,
                last_message: "Welcome back",
                last_response: "Hello from Alice! You said: Welcome back"
              }
            }} = AgentLibrary.call("alice", "agent.greet", %{"message" => "Welcome back"}, opts)

    assert {:ok, [%AgentView{id: "alice", status: :running}]} = AgentLibrary.list(opts)
  end

  test "external Agent IDs stay validated strings" do
    assert {:error, %Jido.Error.ValidationError{}} =
             AgentLibrary.create(Capabilities.greeter_request("Not Valid", "Unsafe"),
               jido: Jidoka.Jido,
               topology_id: "unused"
             )
  end
end
