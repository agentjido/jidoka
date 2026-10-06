defmodule Jidoka.Release.AuditTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Persistence.Store, as: PersistenceStore
  alias Jidoka.Actors
  alias Jidoka.Actors.{Actor, Domain}
  alias Jidoka.Release.Audit
  alias JidokaTest.ActorDocuments

  test "audit returns counts and digests without durable content" do
    secret = "private-audit-value"
    document = ActorDocuments.greeter("audit-actor", secret)

    assert :ok = Actors.import_missing([document])
    persistence = Jidoka.Storage.persistence()

    assert :ok =
             PersistenceStore.compare_and_swap(
               persistence,
               <<0, 1, 2>>,
               :not_found,
               <<255, 0, 7, 9>>
             )

    assert {:ok, manifest} = Audit.run()
    assert manifest.compiled_target == Jidoka.Storage.target()
    assert manifest.actor_count == 1
    assert manifest.event_count == 2
    assert manifest.checkpoint_count == 1
    assert manifest.actor_digest == manifest.replay_digest

    for field <- [
          :schema_fingerprint,
          :actor_digest,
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
    document = ActorDocuments.greeter("audit-mismatch", "Original")
    assert :ok = Actors.import_missing([document])

    actor = Ash.get!(Actor, "audit-mismatch", domain: Domain)

    assert {:ok, %Actor{name: "Changed outside the event stream"}} =
             actor
             |> Ash.Changeset.for_update(:update, %{name: "Changed outside the event stream"})
             |> Ash.update(domain: Domain)

    assert {:error, :actor_projection_mismatch} = Audit.run()
  end
end
