defmodule Jidoka.Release.AuditTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Persistence.Store, as: PersistenceStore
  alias Jidoka.Agents
  alias Jidoka.Agents.{Agent, Domain}
  alias Jidoka.Release.Audit
  alias JidokaTest.AgentDocuments

  test "audit returns counts and digests without durable content" do
    secret = "private-audit-value"
    document = AgentDocuments.greeter("audit-agent", secret)

    assert :ok = Agents.import_missing([document])
    persistence = Jidoka.Storage.Checkpoints.adapter()

    assert :ok =
             PersistenceStore.compare_and_swap(
               persistence,
               <<0, 1, 2>>,
               :not_found,
               <<255, 0, 7, 9>>
             )

    assert {:ok, manifest} = Audit.run()
    assert manifest.compiled_target == Jidoka.Storage.Profile.target()
    assert manifest.agent_count == 1
    assert manifest.event_count == 2
    assert manifest.checkpoint_count == 1
    assert manifest.agent_digest == manifest.replay_digest

    for field <- [
          :schema_fingerprint,
          :agent_digest,
          :event_digest,
          :replay_digest,
          :checkpoint_digest
        ] do
      assert manifest[field] =~ ~r/^[a-f0-9]{64}$/
    end

    evidence = inspect(manifest)
    refute evidence =~ secret
    refute evidence =~ inspect(<<255, 0, 7, 9>>)
  end

  test "audit rejects a projection that does not match canonical replay" do
    document = AgentDocuments.greeter("audit-mismatch", "Original")
    assert :ok = Agents.import_missing([document])

    agent = Ash.get!(Agent, "audit-mismatch", domain: Domain)

    assert {:ok, %Agent{name: "Changed outside the event stream"}} =
             agent
             |> Ash.Changeset.for_update(:update, %{name: "Changed outside the event stream"})
             |> Ash.update(domain: Domain)

    assert {:error, :agent_projection_mismatch} = Audit.run()
  end
end
