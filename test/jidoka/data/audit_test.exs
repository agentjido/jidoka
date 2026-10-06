defmodule Jidoka.Data.AuditTest do
  use Jidoka.DataCase, async: false

  alias Jido.Persistence.Ecto, as: JidoEcto
  alias Jidoka.Agents.Store
  alias Jidoka.Data.Audit
  alias JidokaTest.AgentDocuments

  test "audit returns counts and digests without durable content" do
    secret = "private-audit-value"
    document = AgentDocuments.greeter("audit-agent", secret)

    assert {:ok, _agent} = Store.save(document)
    assert {:ok, _agent} = Store.start("audit-agent")
    assert :ok = JidoEcto.put(<<0, 1, 2>>, <<255, 0, 7, 9>>, repo: Jidoka.Data.repo())

    assert {:ok, manifest} = Audit.run()
    assert manifest.compiled_target == Jidoka.Data.target()
    assert manifest.agent_count == 1
    assert manifest.event_count == 2
    assert manifest.checkpoint_count == 1

    for field <- [:agent_digest, :event_digest, :replay_digest, :checkpoint_digest] do
      assert manifest[field] =~ ~r/^[a-f0-9]{64}$/
    end

    evidence = inspect(manifest)
    refute evidence =~ secret
    refute evidence =~ inspect(<<255, 0, 7, 9>>)
  end
end
