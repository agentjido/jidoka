defmodule Jidoka.Release.AuditTest do
  use ExUnit.Case, async: false
  use Mimic

  import ExUnit.CaptureIO

  alias Jido.Persistence.Store, as: PersistenceStore
  alias Ecto.Adapters.SQL
  alias Jidoka.{Agents, Release}
  alias Jidoka.Release.{Audit, Schema}
  alias Jidoka.Storage

  setup tags do
    unless tags[:unit], do: Jidoka.StorageCase.setup_sandbox(tags)
    :ok
  end

  @tag :unit
  test "returns stable fingerprints and reports a change without including private content" do
    repo = Storage.repo()
    target = Storage.target()
    version = 14

    catalog = %{
      columns: %{"agents" => ["id", "document"]},
      migration_versions: [version]
    }

    document = %{"prompt" => "private instructions", "id" => "reviewer"}

    checkpoint = %{
      key: "checkpoint-key",
      value: "private bytes",
      write_token: "private token"
    }

    stub(Agents, :list, fn -> {:ok, [%{document: document}]} end)

    stub(SQL, :query, fn
      ^repo, "SELECT count(*) FROM jidoka_agent_revision", [] -> {:ok, %{rows: [[3]]}}
      ^repo, "SELECT version FROM schema_migrations" <> _, [] -> {:ok, %{rows: [[version]]}}
    end)

    stub(Schema, :catalog, fn ^repo, _query, ^target -> {:ok, catalog} end)
    stub(Schema, :validate, fn ^catalog, ^target, :current -> :ok end)

    expect(Storage, :checkpoint_records, 2, fn -> {:ok, [checkpoint]} end)
    expect(Storage, :checkpoint_records, fn -> {:ok, [%{checkpoint | value: "new bytes"}]} end)

    expect(Ecto.Migrator, :with_repo, fn ^repo, operation -> {:ok, operation.(repo), []} end)

    assert {:ok, first} = Release.audit_report()
    repeated = capture_io(fn -> assert :ok = Release.audit() end) |> Jason.decode!()
    assert {:ok, changed} = Release.audit_report()

    assert %{
             compiled_target: ^target,
             migration_versions: [^version],
             agent_count: 1,
             revision_count: 3,
             checkpoint_count: 1
           } = first

    assert first.agent_digest == repeated["agent_digest"]
    assert first.schema_fingerprint == changed.schema_fingerprint
    assert first.checkpoint_digest == repeated["checkpoint_digest"]
    assert first.checkpoint_digest != changed.checkpoint_digest

    evidence = Jason.encode!(first)

    for private <- [document["prompt"], checkpoint.value, checkpoint.write_token] do
      refute evidence =~ private
    end
  end

  @tag :unit
  test "stops after a failed count or a missing migration ledger" do
    repo = Storage.repo()

    stub(Agents, :list, fn -> {:ok, []} end)

    expect(SQL, :query, fn ^repo, "SELECT count(*) FROM jidoka_agent_revision", [] ->
      {:error, "private driver error"}
    end)

    reject(Schema, :catalog, 3)
    assert {:error, :audit_failed} = Audit.run()

    expect(SQL, :query, fn ^repo, "SELECT count(*) FROM jidoka_agent_revision", [] ->
      {:ok, %{rows: [[0]]}}
    end)

    expect(SQL, :query, fn ^repo, "SELECT version FROM schema_migrations" <> _, [] ->
      {:error, "private driver error"}
    end)

    assert {:error, :migration_ledger_unavailable} = Audit.run()
  end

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
