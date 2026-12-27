defmodule Jidoka.Release.SchemaContractBranchesTest do
  use ExUnit.Case, async: true

  @moduletag :unit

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

    assert {:ok, catalog} = Schema.catalog(Jidoka.Repo.Postgres, query, :server)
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
             Schema.catalog(Jidoka.Repo.Postgres, malformed_query, :server)

    unavailable = fn _repo, _statement, [] -> {:error, :offline} end
    assert {:error, :catalog_unavailable} = Schema.catalog(:repo, unavailable, :server)

    assert {:error, {:schema_check_failed, {:catalog, :catalog_unavailable}}} =
             Schema.check(:repo, unavailable, :server)
  end

  test "validates the server migration ledger" do
    minimal = %{
      tables: ["jidoka_users", "jidoka_settings"],
      migration_versions: []
    }

    assert {:error, :migration_ledger} = Schema.validate(minimal, :server, :migration_source)
    assert :ok = Schema.validate(%{minimal | migration_versions: [1]}, :server, :migration_source)
  end

  test "builds the SQLite catalog in primary key order and normalizes SQL definitions" do
    fetch = fn
      "SELECT name, sql FROM sqlite_master" <> _ ->
        {:ok,
         [
           [
             "jidoka_agent_revision",
             "CREATE TABLE jidoka_agent_revision (
  agent_id TEXT, version INTEGER)"
           ]
         ]}

      "SELECT tbl_name, name," <> _ ->
        {:ok,
         [
           [
             "jidoka_agent_revision",
             "by_version",
             "CREATE INDEX by_version
ON jidoka_agent_revision (version)"
           ]
         ]}

      "PRAGMA table_info('jidoka_agent_revision')" ->
        {:ok, [[0, "agent_id", " TEXT ", 1, nil, 2], [1, "version", "INTEGER", 0, "  1  ", 1]]}

      "PRAGMA table_info(" <> _ ->
        {:ok, []}

      "SELECT version FROM schema_migrations ORDER BY version" ->
        {:ok, [[1], [4]]}
    end

    assert {:ok, catalog} = Schema.sqlite_catalog(fetch)
    assert catalog.tables == ["jidoka_agent_revision"]
    assert catalog.columns["jidoka_agent_revision"] == ["agent_id", "version"]
    assert catalog.primary_keys["jidoka_agent_revision"] == ["version", "agent_id"]
    assert catalog.migration_versions == [1, 4]

    assert catalog.column_details["jidoka_agent_revision"] == %{
             "agent_id" => %{type: "text", nullable: false, default: ""},
             "version" => %{type: "integer", nullable: true, default: "1"}
           }

    assert [
             %{
               name: "by_version",
               definition: "CREATE INDEX by_version ON jidoka_agent_revision (version)"
             }
           ] =
             catalog.indexes

    assert {:error, :required_tables} = Schema.validate(catalog, :desktop, :current)
  end

  test "propagates a failed SQLite column read before consulting the ledger" do
    query = fn
      :repo, "SELECT " <> _, [] ->
        {:ok, %{rows: []}}

      :repo, "PRAGMA " <> _, [] ->
        {:error, :file_unavailable}
    end

    assert {:error, :catalog_unavailable} = Schema.catalog(:repo, query, :desktop)
  end

  test "accepts the released Desktop schema and classifies each contract violation" do
    # These rows come from the Desktop migration catalog. They contain schema metadata only.
    fixture =
      Path.join(__DIR__, "fixtures/desktop_catalog.json")
      |> File.read!()
      |> Jason.decode!()

    query = fn
      :repo, "SELECT name, sql FROM sqlite_master" <> _, [] ->
        {:ok, %{rows: fixture["tables"]}}

      :repo, "SELECT tbl_name, name," <> _, [] ->
        {:ok, %{rows: fixture["indexes"]}}

      :repo, "PRAGMA table_info('" <> table, [] ->
        {:ok, %{rows: Map.fetch!(fixture["columns"], String.trim_trailing(table, "')"))}}

      :repo, "SELECT version FROM schema_migrations ORDER BY version", [] ->
        {:ok, %{rows: fixture["versions"]}}
    end

    assert :ok = Schema.check(:repo, query, :desktop)
    assert {:ok, catalog} = Schema.catalog(:repo, query, :desktop)

    violations = [
      {:required_tables, %{catalog | tables: List.delete(catalog.tables, "jidoka_settings")}},
      {:required_columns, update_in(catalog.columns["jidoka_settings"], &List.delete(&1, "key"))},
      {:column_contracts,
       put_in(catalog.column_details["jidoka_settings"]["key"].type, "integer")},
      {:column_contracts,
       put_in(catalog.column_details["jidoka_settings"]["schema_version"].default, "0")},
      {:primary_keys,
       put_in(catalog.primary_keys["jidoka_agent_revision"], ["version", "agent_id"])},
      {:required_indexes, %{catalog | indexes: []}},
      {:required_constraints, %{catalog | constraints: []}},
      {:migration_ledger,
       %{
         catalog
         | migration_versions: List.delete(catalog.migration_versions, 20_261_207_132_703)
       }}
    ]

    for {reason, catalog} <- violations do
      assert Schema.validate(catalog, :desktop, :current) == {:error, reason}
    end
  end
end
