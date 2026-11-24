defmodule Jidoka.Release.AuditTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Persistence.Store, as: PersistenceStore
  alias Jidoka.Release.Audit

  test "audit returns counts and digests without durable content" do
    secret = "private-audit-value"
    document = JidokaTest.DefinitionFixtures.document("audit-agent", secret)
    assert {:ok, _} = Jidoka.create_agent(document)
    persistence = Jidoka.Storage.checkpoint_adapter()

    assert :ok =
             PersistenceStore.compare_and_swap(
               persistence,
               <<0, 1, 2>>,
               :not_found,
               <<255, 0, 7, 9>>
             )

    assert {:ok, manifest} = Audit.run()
    assert manifest.compiled_target == Jidoka.Storage.target()
    assert manifest.agent_count == 1
    assert manifest.revision_count == 1
    assert manifest.checkpoint_count == 1

    for field <- [
          :schema_fingerprint,
          :agent_digest,
          :checkpoint_digest
        ] do
      assert manifest[field] =~ ~r/^[a-f0-9]{64}$/
    end

    evidence = inspect(manifest)
    refute evidence =~ secret
    refute evidence =~ inspect(<<255, 0, 7, 9>>)
  end
end
