defmodule Jidoka.Release.AuditTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Persistence.Store, as: PersistenceStore
  alias Jidoka.Actors.Store
  alias Jidoka.Release.Audit
  alias JidokaTest.ActorDocuments

  test "audit returns counts and digests without durable content" do
    secret = "private-audit-value"
    document = ActorDocuments.greeter("audit-actor", secret)

    assert {:ok, _actor} = Store.save(document)
    assert {:ok, _actor} = Store.start("audit-actor")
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

    for field <- [:actor_digest, :event_digest, :replay_digest, :checkpoint_digest] do
      assert manifest[field] =~ ~r/^[a-f0-9]{64}$/
    end

    evidence = inspect(manifest)
    refute evidence =~ secret
    refute evidence =~ inspect(<<255, 0, 7, 9>>)
  end
end
