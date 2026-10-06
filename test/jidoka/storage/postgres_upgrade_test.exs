defmodule Jidoka.Storage.PostgresUpgradeTest do
  use Jidoka.StorageCase, async: false

  if Application.compile_env!(:jidoka, :storage).target == :server do
    alias Jido.Persistence.Ecto, as: JidoEcto
    alias Jido.Persistence.Store, as: PersistenceStore
    alias Jidoka.Agents.{Store, StoredAgent}
    alias JidokaTest.{AgentDocuments, PreAshFixture}
    alias JidokaTest.PreAshFixture.{Agent, AgentEvent}

    test "Ash preserves and extends a pre-Ash PostgreSQL database" do
      ledger_before = migration_ledger()
      catalog_before = catalog_digest()
      fixture = PreAshFixture.seed!(Repo)

      checkpoint_key = <<0, 1, 2, 3, 0>>
      checkpoint_value = <<255, 0, 7, 9, 0>>
      assert :ok = JidoEcto.put(checkpoint_key, checkpoint_value, repo: Repo)

      assert {:ok,
              %StoredAgent{
                id: "legacy-eager",
                enabled: true,
                activation: :eager,
                inserted_at: inserted_at,
                definition: definition
              }} = Store.get("legacy-eager")

      assert inserted_at == fixture.timestamp
      assert get_in(definition, ["fixture", "nested", Access.at(0), "unicode"]) == "東京"
      assert get_in(definition, ["fixture", "nested", Access.at(1), "null"]) == nil
      assert get_in(definition, ["fixture", "empty"]) == %{}

      assert {:ok, listed} = Store.list()
      assert Enum.map(listed, & &1.id) == ["legacy-eager", "legacy-lazy"]

      assert {:ok, %StoredAgent{id: "ash-written", enabled: false}} =
               Store.save(AgentDocuments.greeter("ash-written", "Ash Written"))

      assert %Agent{id: "ash-written", enabled: false} = Repo.get!(Agent, "ash-written")

      {legacy_started, legacy_start_event} =
        PreAshFixture.start_agent!(Repo, "ash-written")

      assert legacy_started.version == 2
      assert legacy_start_event.id > 3
      assert {:ok, %StoredAgent{enabled: true, version: 2}} = Store.get("ash-written")

      assert {:ok, %StoredAgent{id: "ash-started", enabled: false}} =
               Store.save(AgentDocuments.greeter("ash-started", "Ash Started"))

      assert {:ok, %StoredAgent{enabled: true, version: 2}} = Store.start("ash-started")

      assert Enum.any?(PreAshFixture.list_agents(Repo), &(&1.id == "ash-started"))
      assert Repo.get!(Agent, "ash-started").version == 2

      appended =
        PreAshFixture.append_event!(
          Repo,
          "ash-started",
          3,
          "agent.observed",
          %{"unicode" => "✓", "empty" => %{}, "null" => nil}
        )

      assert appended.id > legacy_start_event.id
      assert Repo.aggregate(AgentEvent, :count) == 8
      persistence = Jidoka.Storage.persistence()

      assert {:ok, ^checkpoint_value, {:token, token}} =
               PersistenceStore.read(persistence, checkpoint_key)

      next_checkpoint = <<0, 4, 0, 5>>

      assert :ok =
               PersistenceStore.compare_and_swap(
                 persistence,
                 checkpoint_key,
                 {:token, token},
                 next_checkpoint
               )

      assert {:ok, ^next_checkpoint} = JidoEcto.get(checkpoint_key, repo: Repo)

      final_checkpoint = <<0, 6, 0, 7>>
      assert :ok = JidoEcto.put(checkpoint_key, final_checkpoint, repo: Repo)

      assert {:ok, ^final_checkpoint, {:token, _token}} =
               PersistenceStore.read(persistence, checkpoint_key)

      assert migration_ledger() == ledger_before
      assert catalog_digest() == catalog_before
    end

    defp migration_ledger do
      %{rows: rows} =
        Ecto.Adapters.SQL.query!(
          Repo,
          "SELECT version FROM schema_migrations ORDER BY version",
          []
        )

      List.flatten(rows)
    end

    defp catalog_digest do
      %{rows: rows} =
        Ecto.Adapters.SQL.query!(
          Repo,
          """
          SELECT table_name, column_name, data_type, is_nullable, column_default
          FROM information_schema.columns
          WHERE table_schema = current_schema()
            AND table_name IN ('jidoka_agents', 'jidoka_agent_events', 'jido_persistence_records')
          ORDER BY table_name, ordinal_position
          """,
          []
        )

      :crypto.hash(:sha256, :erlang.term_to_binary(rows, [:deterministic]))
    end
  else
    test "PostgreSQL upgrade qualification belongs to the Server artifact" do
      assert Jidoka.Storage.target() == :desktop
    end
  end
end
