defmodule Jidoka.AssistantTest do
  use Jidoka.DataCase, async: false

  alias Jido.Topology.Runtime
  alias Jidoka.Agents.Assistant

  test "the static AI Agent completes and restores a persisted request" do
    topology_id = "assistant-test/" <> Ecto.UUID.generate()
    child = {Jidoka.Topology, jido: Jidoka.Jido, id: topology_id, activation: :lazy}
    mock = start_supervised!({Jido.AI.Test.MockLLM, script: [%{reply: {:text, "ready"}}]})

    start_supervised!(child)
    server = activate(topology_id)
    context = %{ai: %{assistant: %{options: Jido.AI.Test.MockLLM.options(mock)}}}

    assert {:ok, "ready"} =
             Assistant.ask_sync(server, "Confirm that you are ready.",
               context: context,
               timeout: 30_000
             )

    assert Jido.AgentServer.agent(server).state.answer == "ready"

    stop_supervised!({Runtime, topology_id})
    start_supervised!(child)

    restored = activate(topology_id) |> Jido.AgentServer.agent()
    assert restored.state.answer == "ready"
  end

  defp activate(topology_id) do
    assert :ok = Runtime.activate(Jidoka.Jido, topology_id, :assistant)
    assert :ok = Runtime.await_ready(Jidoka.Jido, topology_id, 30_000)

    server = Runtime.whereis_member(Jidoka.Jido, topology_id, :assistant)
    assert is_pid(server)

    server
  end
end
