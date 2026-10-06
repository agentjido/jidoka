defmodule Jidoka.Storage.SchemaCompatibilityTest do
  use ExUnit.Case, async: false

  alias Jido.Persistence.Ecto, as: JidoEcto
  alias Jido.Persistence.Store, as: PersistenceStore
  alias Jidoka.Agents.{Agent, AgentEvent, Domain}
  alias JidokaTest.{AgentDocuments, LegacyEctoSchema}
  alias JidokaTest.PreAshFixture.Agent, as: LegacyAgent
  alias JidokaTest.PreAshFixture.AgentEvent, as: LegacyAgentEvent

  setup do
    repo = Jidoka.Storage.repo()
    :ok = Jidoka.StorageCase.setup_sandbox(%{async: false})
    {:ok, repo: repo}
  end

  test "shared resources retain the legacy model and selected data layer" do
    assert Ash.Domain.Info.resources(Domain) == [Agent, AgentEvent]
    assert Ash.DataLayer.data_layer(Agent) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(AgentEvent) == Jidoka.Storage.data_layer()

    assert AshPostgres.DataLayer.Info.table(Agent) == "jidoka_agents"
    assert AshPostgres.DataLayer.Info.repo(Agent, :read) == Jidoka.Repo
    assert AshSqlite.DataLayer.Info.table(Agent) == "jidoka_agents"
    assert AshSqlite.DataLayer.Info.repo(Agent) == Jidoka.SqliteRepo

    assert LegacyAgent.__schema__(:source) == "jidoka_agents"
    assert LegacyAgentEvent.__schema__(:source) == "jidoka_agent_events"
    assert legacy_columns(LegacyAgent) == LegacyEctoSchema.agent_columns()
    assert legacy_columns(LegacyAgentEvent) == LegacyEctoSchema.event_columns()

    assert AgentEvent
           |> Ash.Resource.Info.actions()
           |> Enum.map(& &1.type)
           |> Enum.sort() == [:create, :read]
  end

  test "legacy Ecto and Ash round-trip the same logical values", %{repo: repo} do
    ash_id = "ash-round-trip"
    document = AgentDocuments.greeter(ash_id, "Ash round trip")

    assert {:ok, %Agent{id: ^ash_id, activation: :eager}} =
             Agent
             |> Ash.Changeset.for_create(:create, resource_attributes(document, :eager))
             |> Ash.create(domain: Domain)

    assert %LegacyAgent{
             id: ^ash_id,
             activation: :eager,
             enabled: false,
             definition: definition,
             initial_state: initial_state
           } = legacy = repo.get!(LegacyAgent, ash_id)

    assert definition == Map.drop(document, ["id", "name", "description", "initial_state"])
    assert initial_state == document["initial_state"]

    assert {:ok, %LegacyAgent{enabled: true, version: 2}} =
             legacy |> LegacyAgent.start_changeset() |> repo.update()

    assert {:ok, %Agent{enabled: true, version: 2}} = Ash.get(Agent, ash_id, domain: Domain)

    assert {:ok, %AgentEvent{id: event_id}} =
             AgentEvent
             |> Ash.Changeset.for_create(:create, %{
               subject_type: "agent",
               subject_id: ash_id,
               subject_version: 1,
               event_type: "agent.created",
               event_version: 1,
               data: %{"definition" => document},
               metadata: %{"source" => "test"}
             })
             |> Ash.create(domain: Domain)

    assert is_integer(event_id)
    assert repo.get!(LegacyAgentEvent, event_id).data == %{"definition" => document}

    legacy_id = "legacy-round-trip"
    legacy_document = AgentDocuments.greeter(legacy_id, "Legacy round trip")

    assert {:ok, %LegacyAgent{id: ^legacy_id}} =
             legacy_document
             |> resource_attributes(:lazy)
             |> LegacyAgent.create_changeset()
             |> repo.insert()

    assert {:ok, %Agent{id: ^legacy_id, activation: :lazy, enabled: false}} =
             Ash.get(Agent, legacy_id, domain: Domain)
  end

  test "the selected database keeps the table, index, ledger, and checkpoint contract", %{
    repo: repo
  } do
    assert_catalog(repo)

    key = <<0, 1, 2, 3>>
    value = <<255, 0, 7, 9>>
    assert :ok = JidoEcto.put(key, value, repo: repo)
    assert {:ok, ^value} = JidoEcto.get(key, repo: repo)

    persistence = Jidoka.Storage.persistence()
    assert {:ok, ^value, {:token, token}} = PersistenceStore.read(persistence, key)

    next_value = <<255, 0, 8, 9>>

    assert :ok =
             PersistenceStore.compare_and_swap(persistence, key, {:token, token}, next_value)

    assert {:ok, ^next_value} = JidoEcto.get(key, repo: repo)
  end

  defp legacy_columns(resource) do
    Enum.map(resource.__schema__(:fields), fn field ->
      type = resource.__schema__(:type, field)
      default = Map.fetch!(resource.__struct__(), field)
      {field, normalized_ecto_type(type), false, default}
    end)
  end

  defp normalized_ecto_type({:parameterized, {Ecto.Enum, _}}),
    do: {:parameterized, Ecto.Enum}

  defp normalized_ecto_type(type), do: type

  defp resource_attributes(document, activation) do
    %{
      id: document["id"],
      name: document["name"],
      description: document["description"],
      definition: Map.drop(document, ["id", "name", "description", "initial_state"]),
      initial_state: document["initial_state"],
      enabled: false,
      activation: activation,
      version: 1
    }
  end

  defp assert_catalog(Jidoka.Repo = repo) do
    assert postgres_columns(repo) == LegacyEctoSchema.postgres_columns()
    assert postgres_indexes(repo) == LegacyEctoSchema.index_columns()

    assert %{rows: [["jidoka_agents_activation", definition]]} =
             Ecto.Adapters.SQL.query!(
               repo,
               """
               SELECT conname, pg_get_constraintdef(oid)
               FROM pg_constraint
               WHERE conname = 'jidoka_agents_activation'
               """,
               []
             )

    assert definition =~ "activation"
    assert definition =~ "eager"
    assert definition =~ "lazy"

    assert %{rows: [[202_610_041_806_08]]} =
             Ecto.Adapters.SQL.query!(repo, "SELECT version FROM schema_migrations", [])
  end

  defp assert_catalog(Jidoka.SqliteRepo = repo) do
    assert sqlite_tables(repo) == [
             "jido_persistence_records",
             "jidoka_agent_events",
             "jidoka_agents"
           ]

    assert sqlite_indexes(repo) == LegacyEctoSchema.index_columns()

    assert normalize_columns(sqlite_columns(repo)) ==
             normalize_columns(LegacyEctoSchema.sqlite_columns())

    assert %{rows: [[sql]]} =
             Ecto.Adapters.SQL.query!(
               repo,
               "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'jidoka_agents'",
               []
             )

    assert sql =~ "jidoka_agents_activation"
    assert sql =~ "activation IN ('eager', 'lazy')"

    assert %{rows: [[202_610_060_019_04]]} =
             Ecto.Adapters.SQL.query!(repo, "SELECT version FROM schema_migrations", [])
  end

  defp postgres_columns(repo) do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(
        repo,
        """
        SELECT table_name, column_name, data_type, character_maximum_length,
               is_nullable = 'YES', column_default
        FROM information_schema.columns
        WHERE table_schema = current_schema()
          AND table_name IN ('jidoka_agents', 'jidoka_agent_events', 'jido_persistence_records')
        ORDER BY table_name, ordinal_position
        """,
        []
      )

    rows
    |> Enum.group_by(&hd/1, fn [_, name, type, size, nullable, default] ->
      {name, type, size, nullable, normalize_postgres_default(default)}
    end)
  end

  defp normalize_postgres_default(nil), do: nil
  defp normalize_postgres_default("nextval(" <> _rest), do: :sequence
  defp normalize_postgres_default("'{}'::jsonb"), do: :empty_map
  defp normalize_postgres_default("''::text"), do: :empty_string
  defp normalize_postgres_default("'lazy'::character varying"), do: :lazy
  defp normalize_postgres_default(default), do: default

  defp postgres_indexes(repo) do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(
        repo,
        """
        SELECT indexname,
               ARRAY(
                 SELECT pg_get_indexdef(indexrelid, position, true)
                 FROM generate_series(1, indnatts) AS position
               )
        FROM pg_indexes
        JOIN pg_index ON indexrelid = indexname::regclass
        WHERE schemaname = current_schema()
          AND tablename IN ('jidoka_agents', 'jidoka_agent_events', 'jido_persistence_records')
        ORDER BY indexname
        """,
        []
      )

    Map.new(rows, fn [name, columns] -> {name, columns} end)
  end

  defp sqlite_tables(repo) do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(
        repo,
        """
        SELECT name FROM sqlite_master
        WHERE type = 'table'
          AND name IN ('jidoka_agents', 'jidoka_agent_events', 'jido_persistence_records')
        ORDER BY name
        """,
        []
      )

    List.flatten(rows)
  end

  defp sqlite_indexes(repo) do
    indexes =
      ["jido_persistence_records", "jidoka_agent_events", "jidoka_agents"]
      |> Enum.flat_map(fn table ->
        %{rows: rows} = Ecto.Adapters.SQL.query!(repo, "PRAGMA index_list(#{table})", [])

        Enum.map(rows, fn [_sequence, name, _unique, _origin, _partial] ->
          %{rows: columns} = Ecto.Adapters.SQL.query!(repo, "PRAGMA index_info(#{name})", [])

          normalized_name =
            case name do
              "sqlite_autoindex_jido_persistence_records_1" -> "jido_persistence_records_pkey"
              "sqlite_autoindex_jidoka_agents_1" -> "jidoka_agents_pkey"
              name -> name
            end

          {normalized_name, Enum.map(columns, fn [_position, _column_id, column] -> column end)}
        end)
      end)
      |> Map.new()

    Map.put(indexes, "jidoka_agent_events_pkey", ["id"])
  end

  defp sqlite_columns(repo) do
    ["jido_persistence_records", "jidoka_agent_events", "jidoka_agents"]
    |> Map.new(fn table ->
      %{rows: rows} = Ecto.Adapters.SQL.query!(repo, "PRAGMA table_info(#{table})", [])

      columns =
        rows
        |> Enum.map(fn [_position, name, type, not_null, default, primary_key] ->
          {name, type, not_null == 1, default, primary_key == 1}
        end)
        |> Enum.sort()

      {table, columns}
    end)
  end

  defp normalize_columns(tables) do
    Map.new(tables, fn {table, columns} -> {table, Enum.sort(columns)} end)
  end
end
