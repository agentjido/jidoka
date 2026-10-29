defmodule Jidoka.Actors.SeedsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors
  alias Jidoka.Actors.{Actor, ActorEvent, Seeds, Store}
  alias JidokaTest.AshData

  test "Alice, Bob, and Jido are valid JSON Actor definitions" do
    assert {:ok, documents} = Seeds.actor_documents()
    assert Enum.map(documents, & &1["id"]) == ["alice", "bob", "jido"]
    assert {:ok, alice} = Seeds.actor_document("alice")
    assert alice == hd(documents)
    assert {:error, :unknown_actor_template} = Seeds.actor_document("missing")

    for document <- documents do
      assert {:ok, canonical} = Actors.validate(document)
      assert canonical == document
    end

    bob = Enum.find(documents, &(&1["id"] == "bob"))
    jido = Enum.find(documents, &(&1["id"] == "jido"))

    assert get_in(bob, ["definition", "definition", "routes", Access.at(0), "path"]) ==
             "actor.greet"

    assert get_in(jido, [
             "definition",
             "definition",
             "plugins",
             Access.at(0),
             "data",
             "reasoning"
           ]) == %{"id" => "jido.ai/reasoning/react", "vsn" => 1}

    assert get_in(jido, [
             "definition",
             "definition",
             "plugins",
             Access.at(0),
             "data",
             "config",
             "stream"
           ]) == true

    assert get_in(jido, [
             "definition",
             "definition",
             "plugins",
             Access.at(0),
             "data",
             "tools"
           ]) == [
             %{"id" => "actions/add/v1", "vsn" => 1},
             %{"id" => "actions/multiply/v1", "vsn" => 1}
           ]
  end

  test "the Jido template injects the selected name and exact model" do
    assert {:ok, document} = Seeds.jido_document("Anchor", "openai:gpt-5-mini")
    assert document["id"] == "jido"
    assert document["name"] == "Anchor"

    assert get_in(document, [
             "definition",
             "definition",
             "plugins",
             Access.at(0),
             "data",
             "config",
             "model"
           ]) == "openai:gpt-5-mini"
  end

  test "startup import records definition and enable events for missing Actors" do
    assert :ok = Seeds.load()

    assert AshData.count(Actor) == 3
    assert AshData.count(ActorEvent) == 6

    assert Enum.all?(
             AshData.actors(),
             &(&1.enabled and &1.stream_version == 2 and &1.definition_version == 1)
           )

    assert AshData.delete_actors!() == 3

    assert {:ok, %{actors: 3, events: 6}} = Actors.rebuild_projection()

    assert Enum.all?(
             AshData.actors(),
             &(&1.enabled and &1.stream_version == 2 and &1.definition_version == 1)
           )
  end

  test "startup import preserves an existing Actor projection" do
    assert {:ok, [alice | _]} = Seeds.actor_documents()
    assert {:ok, %{stored: %{enabled: false}}} = Actors.create(alice)

    assert :ok = Seeds.load()

    assert %Actor{
             enabled: false,
             activation: :lazy,
             stream_version: 1,
             definition_version: 1
           } =
             AshData.actor("alice")

    assert AshData.count(Actor) == 3
    assert AshData.count(ActorEvent) == 5
  end

  test "startup import keeps an archived seed terminal" do
    assert :ok = Seeds.load()
    assert {:ok, _actor} = Store.disable("alice")
    assert :ok = Store.archive("alice")

    assert :ok = Seeds.load()
    assert is_nil(AshData.actor("alice"))

    assert Enum.map(AshData.events(), &{&1.subject_id, &1.event_type}) == [
             {"alice", "actor.created"},
             {"alice", "actor.enabled"},
             {"alice", "actor.disabled"},
             {"alice", "actor.archived"},
             {"bob", "actor.created"},
             {"bob", "actor.enabled"},
             {"jido", "actor.created"},
             {"jido", "actor.enabled"}
           ]
  end

  test "duplicate Actor IDs fail before any event is written" do
    alice = seed_path("alice.json")

    assert {:error, {:duplicate_seed_actor_ids, ["alice"]}} =
             Seeds.load(paths: [alice, alice])

    assert AshData.count(Actor) == 0
    assert AshData.count(ActorEvent) == 0
  end

  test "one invalid JSON Actor prevents the complete import" do
    invalid = temporary_seed!(~s({"id":"invalid","routes":[]}))

    assert {:error, {:invalid_seed_actor, "invalid", _reason}} =
             Seeds.load(paths: [seed_path("alice.json"), invalid])

    assert AshData.count(Actor) == 0
    assert AshData.count(ActorEvent) == 0
  end

  test "seed readers normalize missing, malformed, and scalar JSON files" do
    missing = Path.join(System.tmp_dir!(), "jidoka-missing-seed.json")
    scalar = temporary_seed!(~s(["not", "an", "object"]))
    malformed = temporary_seed!("{")

    assert {:error, :unknown_actor_template} = Seeds.actor_document(:invalid)
    assert {:error, :invalid_jido_actor_configuration} = Seeds.jido_document(:invalid, "model")
    assert {:error, :invalid_jido_actor_configuration} = Seeds.jido_document("Jido", :invalid)

    assert {:error, {:invalid_seed_file, ^missing, :enoent}} =
             Seeds.actor_documents(paths: [missing])

    assert {:error, {:invalid_seed_file, ^scalar, :expected_json_object}} =
             Seeds.actor_documents(paths: [scalar])

    assert {:error, {:invalid_seed_file, ^malformed, %Jason.DecodeError{}}} =
             Seeds.actor_documents(paths: [malformed])
  end

  defp seed_path(name), do: Path.join([:code.priv_dir(:jidoka), "actors", name])

  defp temporary_seed!(contents) do
    path = Path.join(System.tmp_dir!(), "jidoka-seed-#{System.unique_integer([:positive])}.json")
    File.write!(path, contents)
    on_exit(fn -> File.rm(path) end)
    path
  end
end
