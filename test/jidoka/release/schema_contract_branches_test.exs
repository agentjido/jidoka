defmodule Jidoka.Release.SchemaContractBranchesTest do
  use ExUnit.Case, async: true

  alias Jidoka.Release.Schema

  test "builds a normalized PostgreSQL catalog from query rows" do
    query = fn _repo, statement, [] ->
      cond do
        String.contains?(statement, "information_schema.columns") ->
          {:ok,
           %{
             rows: [
               ["jidoka_agents", "id", "CHARACTER VARYING", "NO", nil],
               ["jidoka_agents", "name", "TEXT", "YES", "  'Agent'  "]
             ]
           }}

        String.contains?(statement, "pg_indexes") ->
          {:ok,
           %{
             rows: [
               [
                 "jidoka_agents",
                 "agents_id_index",
                 "CREATE INDEX agents_id_index ON jidoka_agents (id)"
               ]
             ]
           }}

        String.contains?(statement, "pg_constraint") ->
          {:ok,
           %{
             rows: [
               ["jidoka_agents", "agents_pk", ~s|PRIMARY KEY ("id", name)|],
               ["jidoka_agents", "agents_check", "CHECK (id <> '')"]
             ]
           }}

        String.contains?(statement, "schema_migrations") ->
          {:ok, %{rows: [[1], [2]]}}
      end
    end

    assert {:ok, catalog} = Schema.catalog(:repo, query, :server)
    assert catalog.tables == ["jidoka_agents"]
    assert catalog.columns == %{"jidoka_agents" => ["id", "name"]}
    assert catalog.primary_keys == %{"jidoka_agents" => ["id", "name"]}
    assert catalog.migration_versions == [1, 2]
    assert get_in(catalog, [:column_details, "jidoka_agents", "id", :type]) == "character varying"
    assert get_in(catalog, [:column_details, "jidoka_agents", "name", :default]) == "'Agent'"
  end

  test "handles malformed PostgreSQL constraints and unavailable catalogs" do
    malformed_query = fn _repo, statement, [] ->
      cond do
        String.contains?(statement, "information_schema.columns") ->
          {:ok, %{rows: [["jidoka_agents", "id", "text", "NO", ""]]}}

        String.contains?(statement, "pg_indexes") ->
          {:ok, %{rows: []}}

        String.contains?(statement, "pg_constraint") ->
          {:ok, %{rows: [["jidoka_agents", "not-a-primary-key", "PRIMARY KEY malformed"]]}}

        String.contains?(statement, "schema_migrations") ->
          {:ok, %{rows: [[1]]}}
      end
    end

    assert {:ok, %{primary_keys: %{"jidoka_agents" => []}}} =
             Schema.catalog(:repo, malformed_query, :server)

    unavailable = fn _repo, _statement, [] -> {:error, :offline} end
    assert {:error, :catalog_unavailable} = Schema.catalog(:repo, unavailable, :server)

    assert {:error, {:schema_check_failed, {:catalog, :catalog_unavailable}}} =
             Schema.check(:repo, unavailable, :server)
  end

  test "validates the server migration ledger" do
    minimal = %{
      tables: ["jido_persistence_records", "jidoka_agent_events", "jidoka_agents"],
      migration_versions: []
    }

    assert {:error, :migration_ledger} = Schema.validate(minimal, :server, :migration_source)
    assert :ok = Schema.validate(%{minimal | migration_versions: [1]}, :server, :migration_source)
  end
end
