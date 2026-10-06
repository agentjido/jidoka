defmodule Jidoka.SeedsTest do
  use Jidoka.DataCase, async: false

  alias Jidoka.{Agents, Repo, Seeds}
  alias Jidoka.Agents.Legacy.{Agent, AgentEvent}

  test "Alice, Bob, and Charlie are valid JSON Agent definitions" do
    assert {:ok, documents} = Seeds.agent_documents()
    assert Enum.map(documents, & &1["id"]) == ["alice", "bob", "charlie"]
    assert {:ok, alice} = Seeds.agent_document("alice")
    assert alice == hd(documents)
    assert {:error, :unknown_agent_template} = Seeds.agent_document("missing")

    for document <- documents do
      assert {:ok, canonical} = Agents.validate(document)
      assert canonical == document
    end

    bob = Enum.find(documents, &(&1["id"] == "bob"))

    assert bob["routes"] == [
             %{
               "signal_type" => "agent.greet",
               "action_id" => "actions/greet/v1",
               "defaults" => %{},
               "priority" => 0
             }
           ]
  end

  test "startup import records definition and start events for missing Agents" do
    assert :ok = Seeds.load()

    assert Repo.aggregate(Agent, :count) == 3
    assert Repo.aggregate(AgentEvent, :count) == 6

    assert Enum.all?(Repo.all(Agent), &(&1.enabled and &1.version == 2))

    Repo.delete_all(Agent)

    assert {:ok, %{agents: 3, events: 6}} = Agents.rebuild_projection()
    assert Enum.all?(Repo.all(Agent), &(&1.enabled and &1.version == 2))
  end

  test "startup import preserves an existing Agent projection" do
    assert {:ok, [alice | _]} = Seeds.agent_documents()
    assert {:ok, %{enabled: false}} = Agents.save(alice)

    assert :ok = Seeds.load()

    assert %Agent{enabled: false, activation: :lazy, version: 1} =
             Repo.get!(Agent, "alice")

    assert Repo.aggregate(Agent, :count) == 3
    assert Repo.aggregate(AgentEvent, :count) == 5
  end

  test "duplicate Agent IDs fail before any event is written" do
    alice = seed_path("alice.json")

    assert {:error, {:duplicate_seed_agent_ids, ["alice"]}} =
             Seeds.load(paths: [alice, alice])

    assert Repo.aggregate(Agent, :count) == 0
    assert Repo.aggregate(AgentEvent, :count) == 0
  end

  test "one invalid JSON Agent prevents the complete import" do
    invalid = temporary_seed!(~s({"id":"invalid","routes":[]}))

    assert {:error, {:invalid_seed_agent, "invalid", _reason}} =
             Seeds.load(paths: [seed_path("alice.json"), invalid])

    assert Repo.aggregate(Agent, :count) == 0
    assert Repo.aggregate(AgentEvent, :count) == 0
  end

  defp seed_path(name), do: Path.join([:code.priv_dir(:jidoka), "jido", name])

  defp temporary_seed!(contents) do
    path = Path.join(System.tmp_dir!(), "jidoka-seed-#{System.unique_integer([:positive])}.json")
    File.write!(path, contents)
    on_exit(fn -> File.rm(path) end)
    path
  end
end
