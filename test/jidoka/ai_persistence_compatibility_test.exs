defmodule Jidoka.AIPersistenceCompatibilityTest do
  use ExUnit.Case, async: false

  alias Jido.Codec.{Data, Registry}
  alias Jido.Topology.Runtime

  defmodule Increment do
    use Jido.Action,
      name: "ai_compatibility_increment",
      schema: Zoi.object(%{amount: Zoi.integer() |> Zoi.default(1)})

    @impl true
    def run(%{amount: amount}, context) do
      {:ok, %{context.agent_state | count: context.agent_state.count + amount}}
    end
  end

  test "a neutral AI definition and its state survive a runtime restart without a model call" do
    suffix = System.unique_integer([:positive])
    jido = :"jidoka_ai_compatibility_#{suffix}"
    topology_id = "ai-compatibility"
    store = {Jido.Persistence.ETS, table: :"jidoka_ai_compatibility_#{suffix}"}
    definition = ai_definition()
    desired = desired_topology(topology_id, definition)
    initial = Jido.Topology.new!(%{desired.definition | agents: []})
    registry = registry(desired, definition)

    start_supervised!(
      {Jido,
       name: jido,
       namespace: "jidoka/ai-compatibility/#{suffix}",
       persistence: store,
       codec_registry: registry}
    )

    child = {Runtime, jido: jido, id: topology_id, topology: initial, activation: :lazy}

    start_supervised!(child)

    assert :ok =
             Runtime.add_agent(jido, topology_id, "ai-worker", definition,
               initial_state: %{count: 0}
             )

    assert {:ok, %{state: %{count: 3}}} = increment(jido, topology_id, 3)
    stop_supervised!({Runtime, topology_id})
    start_supervised!(child)

    assert %{agents: 1, active_members: 0, dormant_members: 1, target_revision: 1} =
             Runtime.status(jido, topology_id)

    assert {:ok, %{state: %{count: 5}}} = increment(jido, topology_id, 2)
    assert %{assistant: %Jido.AI.Profile{}} = Jido.AI.Agent.profiles(definition)
  end

  defp ai_definition do
    base =
      Jido.Agent.new!(
        name: "data_defined_ai_compatibility",
        schema:
          Zoi.object(%{
            reply: Zoi.string() |> Zoi.default(""),
            count: Zoi.integer() |> Zoi.default(0)
          }),
        routes: [{"agent.increment", Increment}]
      )

    {:ok, definition} =
      Jido.AI.Authoring.lower(base, [
        %{
          id: :assistant,
          model: :fast,
          routes: ["ai.ask"],
          result: %{into: :reply}
        }
      ])

    definition
  end

  defp desired_topology(id, definition) do
    topology =
      Jido.Topology.new!(%{
        Jidoka.Topology.topology()
        | agents: [
            %{key: "ai-worker", definition: definition, initial_state: %{count: 0}}
          ]
      })

    Jido.Topology.unwrap!(Jido.Topology.instantiate(topology, id: id))
  end

  defp registry(target, definition) do
    {:ok, temporary} = Jido.Topology.Codec.Deriver.topology(target.definition)
    agent = Jido.Agent.instantiate!(definition, id: "ai-worker", state: %{count: 0})

    entries =
      Map.values(temporary.entries) ++
        Data.registry_entries(agent.state) ++ [{:atom, :id}, {:atom, :key}]

    entries
    |> Enum.uniq()
    |> Enum.with_index()
    |> Map.new(fn {{kind, _value} = entry, index} ->
      {"ai-test/#{kind}/#{index}", entry}
    end)
    |> Registry.new!()
  end

  defp increment(jido, topology_id, amount) do
    signal = Jido.Signal.new!("agent.increment", %{amount: amount}, source: "/test")
    Runtime.call(jido, topology_id, "ai-worker", signal)
  end
end
