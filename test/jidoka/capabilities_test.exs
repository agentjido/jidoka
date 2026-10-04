defmodule Jidoka.CapabilitiesTest do
  use Jidoka.DataCase, async: false

  alias Jido.Topology.Runtime
  alias Jidoka.{AgentLibrary, AgentView, CodecRegistry}

  test "the public catalog is a safe view of stable private capabilities" do
    registry = CodecRegistry.registry()
    public = AgentView.capabilities()

    assert Jido.Codec.Registry.stable?(registry)

    assert {:ok, Jido.Agent} =
             Jido.Codec.Registry.resolve(registry, "agents/core/v1", :agent)

    assert {:ok, Jidoka.Actions.Greet} =
             Jido.Codec.Registry.resolve(registry, "actions/greet/v1", :action)

    assert {:ok, Jidoka.Actions.Increment} =
             Jido.Codec.Registry.resolve(registry, "actions/increment/v1", :action)

    assert {:ok, Jidoka.Actions.ResetCounter} =
             Jido.Codec.Registry.resolve(registry, "actions/reset-counter/v1", :action)

    assert {:ok, greeter_schema} =
             Jido.Codec.Registry.resolve(registry, "schemas/greeter/v1", :schema)

    assert {:ok, counter_schema} =
             Jido.Codec.Registry.resolve(registry, "schemas/counter/v1", :schema)

    assert {:ok, Jido.AI.Configuration.Plugin} =
             Jido.Codec.Registry.resolve(
               registry,
               "jido-ai/plugins/configuration/v1",
               :plugin
             )

    assert {:ok, :id} =
             Jido.Codec.Registry.resolve(registry, "jido-ai/atoms/id/v1", :atom)

    assert {:ok, "atoms/id/v1"} = Jido.Codec.Registry.identifier(registry, :atom, :id)

    assert {:ok, _document} = Jido.Topology.Codec.encode(Jidoka.Topology.topology(), registry)

    assert {:ok,
            %{
              label: "Agent",
              greetings: 0,
              last_message: nil,
              last_response: nil
            }} = Zoi.parse(greeter_schema, %{})

    assert {:ok, %{label: "Counter", count: 0, last_change: 0}} =
             Zoi.parse(counter_schema, %{})

    assert MapSet.subset?(
             MapSet.new(["schemas/greeter/v1", "schemas/counter/v1"]),
             required_ids(public["schemas"])
           )

    assert "schemas/assistant/v1" in required_ids(public["schemas"])
    assert "ai-profiles/assistant/v1" in required_ids(public["ai_profiles"])
    assert "models/fast/v1" in required_ids(public["models"])

    assert MapSet.subset?(
             MapSet.new([
               "actions/greet/v1",
               "actions/increment/v1",
               "actions/reset-counter/v1"
             ]),
             required_ids(public["actions"])
           )

    assert public_document?(public)
  end

  test "different schemas and several routes use one general creation contract" do
    {topology_id, opts} = start_topology()

    assert %{
             "status" => "ready",
             "ready" => true,
             "agents" => 0,
             "active_members" => 0,
             "dormant_members" => 0
           } = AgentLibrary.status(opts)

    counter = %{
      "id" => "counter-one",
      "agent_type_id" => "agents/core/v1",
      "name" => "Counter One",
      "description" => "A two-route counter",
      "schema_id" => "schemas/counter/v1",
      "initial_state" => %{"label" => "Counter One", "count" => 5},
      "metadata" => %{"team" => "operations"},
      "routes" => [
        %{
          "signal_type" => "counter.increment",
          "action_id" => "actions/increment/v1",
          "defaults" => %{"amount" => 2}
        },
        %{
          "signal_type" => "counter.reset",
          "action_id" => "actions/reset-counter/v1"
        }
      ]
    }

    assert {:ok,
            %AgentView{
              id: "counter-one",
              source: :data_defined,
              schema_id: "schemas/counter/v1",
              status: :dormant,
              operations: [_, _]
            }} = AgentLibrary.create(counter, opts)

    assert {:ok, %AgentView{id: "greeter-one", schema_id: "schemas/greeter/v1"}} =
             AgentLibrary.create(AgentView.greeter_request("greeter-one", "Greeter One"), opts)

    assert %{target_revision: 2, active_members: 0, dormant_members: 2} =
             Runtime.status(Jidoka.Jido, topology_id)

    assert {:ok, %{state: %{count: 7, last_change: 2}}} =
             AgentLibrary.call("counter-one", "counter.increment", %{}, opts)

    assert {:ok, %{state: %{count: 0, last_change: -7}}} =
             AgentLibrary.call("counter-one", "counter.reset", %{}, opts)

    assert {:ok, agents} = AgentLibrary.list(opts)
    assert Enum.all?(agents, &(AgentView.to_map(&1) |> public_document?()))
    assert Enum.find(agents, &(&1.id == "greeter-one")).status == :dormant
  end

  test "invalid capabilities do not change the accepted target" do
    {topology_id, opts} = start_topology()
    unknown = "hostile_#{System.unique_integer([:positive])}"
    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end

    invalid = [
      %{
        "id" => "wrong-action",
        "schema_id" => "schemas/counter/v1",
        "routes" => [
          %{"signal_type" => "counter.greet", "action_id" => "actions/greet/v1"}
        ]
      },
      %{
        "id" => "unknown-action",
        "schema_id" => "schemas/counter/v1",
        "routes" => [
          %{"signal_type" => "counter.unknown", "action_id" => unknown}
        ]
      },
      %{
        "id" => "duplicate-routes",
        "schema_id" => "schemas/counter/v1",
        "routes" => [
          %{"signal_type" => "counter.change", "action_id" => "actions/increment/v1"},
          %{"signal_type" => "counter.change", "action_id" => "actions/reset-counter/v1"}
        ]
      },
      %{
        "id" => "invalid-state",
        "schema_id" => "schemas/counter/v1",
        "initial_state" => %{"count" => "not-an-integer"},
        "routes" => [
          %{"signal_type" => "counter.increment", "action_id" => "actions/increment/v1"}
        ]
      }
    ]

    for request <- invalid do
      assert {:error, _reason} = AgentLibrary.create(request, opts)
      assert %{target_revision: 0, agents: 0} = Runtime.status(Jidoka.Jido, topology_id)
    end

    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
  end

  defp start_topology do
    topology_id = "test/" <> Ecto.UUID.generate()

    start_supervised!({Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy})

    {topology_id, [jido: Jidoka.Jido, topology_id: topology_id]}
  end

  defp required_ids(entries), do: MapSet.new(entries, & &1["id"])

  defp public_document?(value)
       when is_nil(value) or is_boolean(value) or is_number(value) or is_binary(value),
       do: true

  defp public_document?(value) when is_list(value), do: Enum.all?(value, &public_document?/1)

  defp public_document?(value) when is_map(value) and not is_struct(value) do
    Enum.all?(value, fn {key, item} -> is_binary(key) and public_document?(item) end)
  end

  defp public_document?(_value), do: false
end
