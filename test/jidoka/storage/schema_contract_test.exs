defmodule Jidoka.Storage.SchemaContractTest do
  use ExUnit.Case, async: false

  alias Jido.Persistence.Store, as: PersistenceStore
  alias Jidoka.Accounts.{Token, User}
  alias Jidoka.Accounts.Domain, as: AccountsDomain
  alias Jidoka.Actors.{Actor, ActorEvent}
  alias Jidoka.Actors.Domain, as: ActorsDomain
  alias Jidoka.Inference.Credentials.ProviderCredential
  alias Jidoka.Inference.Credentials.Domain, as: CredentialsDomain
  alias Jidoka.Onboarding.State, as: OnboardingState
  alias Jidoka.Onboarding.Domain, as: OnboardingDomain
  alias Jidoka.Sessions.{Message, Session}
  alias Jidoka.Sessions.Domain, as: SessionsDomain
  alias Jidoka.Settings.Setting
  alias Jidoka.Settings.Domain, as: SettingsDomain
  alias JidokaTest.{ActorDocuments, ActorEctoSchema}
  alias JidokaTest.ActorFixture.Actor, as: EctoActor
  alias JidokaTest.ActorFixture.ActorEvent, as: EctoActorEvent

  setup do
    repo = Jidoka.Storage.repo()
    :ok = Jidoka.StorageCase.setup_sandbox(%{async: false})
    {:ok, repo: repo}
  end

  test "shared Actor resources use the selected data layer and final tables" do
    assert Ash.Domain.Info.resources(ActorsDomain) == [Actor, ActorEvent]
    assert Ash.DataLayer.data_layer(Actor) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(ActorEvent) == Jidoka.Storage.data_layer()

    assert AshPostgres.DataLayer.Info.table(Actor) == "jidoka_actors"
    assert AshPostgres.DataLayer.Info.repo(Actor, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(Actor) == "jidoka_actors"
    assert AshSqlite.DataLayer.Info.repo(Actor) == Jidoka.Repo.Sqlite

    assert EctoActor.__schema__(:source) == "jidoka_actors"
    assert EctoActorEvent.__schema__(:source) == "jidoka_actor_events"
    assert ecto_columns(EctoActor) == ActorEctoSchema.actor_columns()
    assert ecto_columns(EctoActorEvent) == ActorEctoSchema.event_columns()

    assert ActorEvent
           |> Ash.Resource.Info.actions()
           |> Enum.map(& &1.type)
           |> Enum.sort() == [:create, :read]
  end

  test "shared Session resources use the selected data layer and final tables" do
    assert Ash.Domain.Info.resources(SessionsDomain) == [Session, Message]
    assert Ash.DataLayer.data_layer(Session) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(Message) == Jidoka.Storage.data_layer()

    assert AshPostgres.DataLayer.Info.table(Session) == "jidoka_sessions"
    assert AshPostgres.DataLayer.Info.repo(Session, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(Session) == "jidoka_sessions"
    assert AshSqlite.DataLayer.Info.repo(Session) == Jidoka.Repo.Sqlite

    assert AshPostgres.DataLayer.Info.table(Message) == "jidoka_messages"
    assert AshPostgres.DataLayer.Info.repo(Message, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(Message) == "jidoka_messages"
    assert AshSqlite.DataLayer.Info.repo(Message) == Jidoka.Repo.Sqlite
  end

  test "the provider credential resource uses the selected encrypted data layer" do
    assert Ash.Domain.Info.resources(CredentialsDomain) == [ProviderCredential]
    assert Ash.DataLayer.data_layer(ProviderCredential) == Jidoka.Storage.data_layer()

    assert AshPostgres.DataLayer.Info.table(ProviderCredential) ==
             "jidoka_provider_credentials"

    assert AshSqlite.DataLayer.Info.table(ProviderCredential) ==
             "jidoka_provider_credentials"

    assert Ash.Resource.Info.attribute(ProviderCredential, :encrypted_api_key).sensitive?
    assert Ash.Resource.Info.calculation(ProviderCredential, :api_key).sensitive?
  end

  test "the onboarding resource uses both storage definitions and the global table" do
    assert Ash.Domain.Info.resources(OnboardingDomain) == [OnboardingState]
    assert Ash.DataLayer.data_layer(OnboardingState) == Jidoka.Storage.data_layer()

    assert AshPostgres.DataLayer.Info.table(OnboardingState) == "jidoka_onboarding_states"
    assert AshPostgres.DataLayer.Info.repo(OnboardingState, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(OnboardingState) == "jidoka_onboarding_states"
    assert AshSqlite.DataLayer.Info.repo(OnboardingState) == Jidoka.Repo.Sqlite

    attributes = OnboardingState |> Ash.Resource.Info.attributes() |> Enum.map(& &1.name)
    refute :api_key in attributes
    refute :password in attributes
    refute :raw_scan in attributes
  end

  test "the settings resource uses both storage definitions and string keys" do
    assert Ash.Domain.Info.resources(SettingsDomain) == [Setting]
    assert Ash.DataLayer.data_layer(Setting) == Jidoka.Storage.data_layer()

    assert AshPostgres.DataLayer.Info.table(Setting) == "jidoka_settings"
    assert AshPostgres.DataLayer.Info.repo(Setting, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(Setting) == "jidoka_settings"
    assert AshSqlite.DataLayer.Info.repo(Setting) == Jidoka.Repo.Sqlite

    assert Ash.Resource.Info.attribute(Setting, :key).type == Ash.Type.String
  end

  test "Ecto and Ash round-trip the same final Actor values", %{repo: repo} do
    ash_id = "ash-round-trip"
    document = ActorDocuments.greeter(ash_id, "Ash round trip")

    assert {:ok, %Actor{id: ^ash_id, activation: :eager}} =
             Actor
             |> Ash.Changeset.for_create(:create, resource_attributes(document, :eager))
             |> Ash.create(domain: ActorsDomain)

    assert %EctoActor{
             id: ^ash_id,
             activation: :eager,
             enabled: false,
             definition: definition,
             initial_state: initial_state
           } = ecto_actor = repo.get!(EctoActor, ash_id)

    assert definition == Map.drop(document, ["id", "name", "description", "initial_state"])
    assert initial_state == document["initial_state"]

    assert {:ok, %EctoActor{enabled: true, stream_version: 2, definition_version: 1}} =
             ecto_actor |> EctoActor.enable_changeset() |> repo.update()

    assert {:ok, %Actor{enabled: true, stream_version: 2, definition_version: 1}} =
             Ash.get(Actor, ash_id, domain: ActorsDomain)

    assert {:ok, %ActorEvent{id: event_id}} =
             ActorEvent
             |> Ash.Changeset.for_create(:create, %{
               subject_type: "actor",
               subject_id: ash_id,
               subject_version: 1,
               event_type: "actor.created",
               event_version: 1,
               data: %{"definition" => document},
               metadata: %{"source" => "test"}
             })
             |> Ash.create(domain: ActorsDomain)

    assert is_integer(event_id)
    assert repo.get!(EctoActorEvent, event_id).data == %{"definition" => document}

    ecto_id = "ecto-round-trip"
    ecto_document = ActorDocuments.greeter(ecto_id, "Ecto round trip")

    assert {:ok, %EctoActor{id: ^ecto_id}} =
             ecto_document
             |> resource_attributes(:lazy)
             |> EctoActor.create_changeset()
             |> repo.insert()

    assert {:ok, %Actor{id: ^ecto_id, activation: :lazy, enabled: false}} =
             Ash.get(Actor, ecto_id, domain: ActorsDomain)
  end

  test "authentication resources use the selected data layer and final tables" do
    assert Ash.Domain.Info.resources(AccountsDomain) == [User, Token]
    assert Ash.DataLayer.data_layer(User) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(Token) == Jidoka.Storage.data_layer()

    assert AshPostgres.DataLayer.Info.table(User) == "jidoka_users"
    assert AshPostgres.DataLayer.Info.table(Token) == "jidoka_auth_tokens"
    assert AshSqlite.DataLayer.Info.table(User) == "jidoka_users"
    assert AshSqlite.DataLayer.Info.table(Token) == "jidoka_auth_tokens"
  end

  test "the selected database keeps the table, index, ledger, and checkpoint contract", %{
    repo: repo
  } do
    assert_catalog(repo)

    key = <<0, 1, 2, 3>>
    value = <<255, 0, 7, 9>>
    persistence = Jidoka.Storage.persistence()

    assert :ok = PersistenceStore.compare_and_swap(persistence, key, :not_found, value)
    assert {:ok, ^value, {:token, token}} = PersistenceStore.read(persistence, key)

    next_value = <<255, 0, 8, 9>>

    assert :ok =
             PersistenceStore.compare_and_swap(persistence, key, {:token, token}, next_value)

    assert {:ok, ^next_value, {:token, _token}} = PersistenceStore.read(persistence, key)
  end

  test "the selected database rejects invalid Actor version and readiness values", %{repo: repo} do
    document = ActorDocuments.greeter("database-constraints", "Database constraints")

    assert {:ok, %EctoActor{}} =
             document
             |> resource_attributes(:lazy)
             |> EctoActor.create_changeset()
             |> repo.insert()

    assert_constraint_error(
      repo,
      "UPDATE jidoka_actors SET stream_version = 0 WHERE id = 'database-constraints'"
    )

    assert_constraint_error(
      repo,
      "UPDATE jidoka_actors SET definition_version = 0 WHERE id = 'database-constraints'"
    )

    assert_constraint_error(
      repo,
      "UPDATE jidoka_actors SET definition_status = 'unknown' WHERE id = 'database-constraints'"
    )

    assert_constraint_error(
      repo,
      "UPDATE jidoka_actors SET definition_status = 'reset_pending', enabled = true WHERE id = 'database-constraints'"
    )
  end

  defp ecto_columns(resource) do
    Enum.map(resource.__schema__(:fields), fn field ->
      type = resource.__schema__(:type, field)
      default = Map.fetch!(resource.__struct__(), field)
      {field, normalized_ecto_type(type), false, default}
    end)
  end

  defp normalized_ecto_type({:parameterized, {Ecto.Enum, _}}),
    do: {:parameterized, Ecto.Enum}

  defp normalized_ecto_type(type), do: type

  defp assert_constraint_error(repo, statement) do
    assert {:error, :constraint_rejected} =
             repo.transaction(fn ->
               assert {:error, _reason} = Ecto.Adapters.SQL.query(repo, statement, [])
               repo.rollback(:constraint_rejected)
             end)
  end

  defp resource_attributes(document, activation) do
    %{
      id: document["id"],
      name: document["name"],
      description: document["description"],
      definition: Map.drop(document, ["id", "name", "description", "initial_state"]),
      initial_state: document["initial_state"],
      enabled: false,
      activation: activation,
      stream_version: 1,
      definition_version: 1,
      definition_status: :ready
    }
  end

  defp assert_catalog(Jidoka.Repo.Postgres = repo) do
    assert postgres_tables(repo) == [
             "jido_persistence_records",
             "jidoka_actor_events",
             "jidoka_actors",
             "jidoka_auth_tokens",
             "jidoka_messages",
             "jidoka_onboarding_states",
             "jidoka_provider_credentials",
             "jidoka_sessions",
             "jidoka_settings",
             "jidoka_users"
           ]

    assert postgres_columns(repo) == ActorEctoSchema.postgres_columns()
    assert postgres_indexes(repo) == ActorEctoSchema.index_columns()

    assert %{rows: rows} =
             Ecto.Adapters.SQL.query!(
               repo,
               """
               SELECT conname, pg_get_constraintdef(oid)
               FROM pg_constraint
               WHERE conname LIKE 'jidoka_actors_%'
                 AND contype = 'c'
               ORDER BY conname
               """,
               []
             )

    constraints = Map.new(rows, fn [name, definition] -> {name, definition} end)
    assert constraints["jidoka_actors_activation"] =~ "activation"
    assert constraints["jidoka_actors_stream_version_positive"] =~ "stream_version > 0"

    assert constraints["jidoka_actors_definition_version_positive"] =~
             "definition_version > 0"

    assert constraints["jidoka_actors_definition_status"] =~ "reset_pending"
    assert constraints["jidoka_actors_pending_disabled"] =~ "enabled"

    assert %{rows: onboarding_rows} =
             Ecto.Adapters.SQL.query!(
               repo,
               """
               SELECT conname, pg_get_constraintdef(oid)
               FROM pg_constraint
               WHERE conname LIKE 'jidoka_onboarding_states_%'
                 AND contype = 'c'
               ORDER BY conname
               """,
               []
             )

    onboarding_constraints =
      Map.new(onboarding_rows, fn [name, definition] -> {name, definition} end)

    assert onboarding_constraints["jidoka_onboarding_states_global_id"] =~ "global"
    assert onboarding_constraints["jidoka_onboarding_states_phase"] =~ "owner_required"
    assert onboarding_constraints["jidoka_onboarding_states_connection_source"] =~ "environment"

    assert onboarding_constraints["jidoka_onboarding_states_connection_complete"] =~
             "connection_model"

    assert %{
             rows: [
               [202_610_041_806_08],
               [202_610_272_109_22],
               [202_610_272_152_06],
               [202_610_272_318_10],
               [202_610_280_006_56],
               [202_610_282_100_00],
               [202_610_291_936_03],
               [202_610_292_156_57]
             ]
           } =
             Ecto.Adapters.SQL.query!(
               repo,
               "SELECT version FROM schema_migrations ORDER BY version",
               []
             )
  end

  defp assert_catalog(Jidoka.Repo.Sqlite = repo) do
    assert sqlite_tables(repo) == [
             "jido_persistence_records",
             "jidoka_actor_events",
             "jidoka_actors",
             "jidoka_auth_tokens",
             "jidoka_messages",
             "jidoka_onboarding_states",
             "jidoka_provider_credentials",
             "jidoka_sessions",
             "jidoka_settings",
             "jidoka_users"
           ]

    assert sqlite_indexes(repo) == ActorEctoSchema.index_columns()

    assert normalize_columns(sqlite_columns(repo)) ==
             normalize_columns(ActorEctoSchema.sqlite_columns())

    assert %{rows: [[sql]]} =
             Ecto.Adapters.SQL.query!(
               repo,
               "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'jidoka_actors'",
               []
             )

    assert sql =~ "jidoka_actors_activation"
    assert sql =~ "activation IN ('eager', 'lazy')"
    assert sql =~ "jidoka_actors_stream_version_positive"
    assert sql =~ "stream_version > 0"
    assert sql =~ "jidoka_actors_definition_version_positive"
    assert sql =~ "definition_version > 0"
    assert sql =~ "jidoka_actors_definition_status"
    assert sql =~ "definition_status IN ('ready', 'reset_pending')"
    assert sql =~ "jidoka_actors_pending_disabled"
    assert sql =~ "definition_status <> 'reset_pending' OR enabled = false"

    assert %{rows: [[onboarding_sql]]} =
             Ecto.Adapters.SQL.query!(
               repo,
               "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'jidoka_onboarding_states'",
               []
             )

    assert onboarding_sql =~ "jidoka_onboarding_states_global_id"
    assert onboarding_sql =~ "id = 'global'"
    assert onboarding_sql =~ "jidoka_onboarding_states_phase"
    assert onboarding_sql =~ "owner_required"
    assert onboarding_sql =~ "jidoka_onboarding_states_connection_source"
    assert onboarding_sql =~ "jidoka_onboarding_states_connection_complete"

    assert %{rows: [[settings_sql]]} =
             Ecto.Adapters.SQL.query!(
               repo,
               "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'jidoka_settings'",
               []
             )

    assert settings_sql =~ "jidoka_settings_scope_type"
    assert settings_sql =~ "scope_type IN ('system', 'user')"
    assert settings_sql =~ "jidoka_settings_schema_version_positive"

    assert %{
             rows: [
               [202_610_060_019_04],
               [202_610_272_109_42],
               [202_610_272_152_23],
               [202_610_272_319_00],
               [202_610_280_007_55],
               [202_610_282_100_00],
               [202_610_291_935_46],
               [202_610_292_157_19]
             ]
           } =
             Ecto.Adapters.SQL.query!(
               repo,
               "SELECT version FROM schema_migrations ORDER BY version",
               []
             )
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
          AND table_name IN ('jidoka_actors', 'jidoka_actor_events', 'jidoka_messages', 'jidoka_onboarding_states', 'jidoka_provider_credentials', 'jidoka_sessions', 'jidoka_settings', 'jido_persistence_records')
        ORDER BY table_name, ordinal_position
        """,
        []
      )

    rows
    |> Enum.group_by(&hd/1, fn [_, name, type, size, nullable, default] ->
      {name, type, size, nullable, normalize_postgres_default(default)}
    end)
  end

  defp postgres_tables(repo) do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(
        repo,
        """
        SELECT table_name
        FROM information_schema.tables
        WHERE table_schema = current_schema()
          AND table_type = 'BASE TABLE'
          AND table_name <> 'schema_migrations'
        ORDER BY table_name
        """,
        []
      )

    List.flatten(rows)
  end

  defp normalize_postgres_default(nil), do: nil
  defp normalize_postgres_default("nextval(" <> _rest), do: :sequence
  defp normalize_postgres_default("'{}'::jsonb"), do: :empty_map
  defp normalize_postgres_default("''::text"), do: :empty_string
  defp normalize_postgres_default("'lazy'::character varying"), do: :lazy
  defp normalize_postgres_default("'ready'::character varying"), do: :ready
  defp normalize_postgres_default("'open'::character varying"), do: :open
  defp normalize_postgres_default("'New conversation'::text"), do: :new_conversation
  defp normalize_postgres_default("'global'::character varying"), do: :global
  defp normalize_postgres_default("'welcome'::character varying"), do: :welcome
  defp normalize_postgres_default("'Jido'::character varying"), do: :jido
  defp normalize_postgres_default("(now() AT TIME ZONE 'utc'::text)"), do: :utc_now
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
          AND tablename IN ('jidoka_actors', 'jidoka_actor_events', 'jidoka_messages', 'jidoka_onboarding_states', 'jidoka_provider_credentials', 'jidoka_sessions', 'jidoka_settings', 'jido_persistence_records')
        ORDER BY indexname
        """,
        []
      )

    Map.new(rows, fn [name, columns] ->
      {name, Enum.map(columns, &String.trim(&1, ~s(")))}
    end)
  end

  defp sqlite_tables(repo) do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(
        repo,
        """
        SELECT name FROM sqlite_master
        WHERE type = 'table'
          AND name NOT LIKE 'sqlite_%'
          AND name NOT LIKE '__turso_internal_%'
          AND name <> 'schema_migrations'
        ORDER BY name
        """,
        []
      )

    List.flatten(rows)
  end

  defp sqlite_indexes(repo) do
    indexes =
      [
        "jido_persistence_records",
        "jidoka_actor_events",
        "jidoka_actors",
        "jidoka_messages",
        "jidoka_onboarding_states",
        "jidoka_provider_credentials",
        "jidoka_settings",
        "jidoka_sessions"
      ]
      |> Enum.flat_map(fn table ->
        %{rows: rows} = Ecto.Adapters.SQL.query!(repo, "PRAGMA index_list(#{table})", [])

        Enum.map(rows, fn [_sequence, name, _unique, _origin, _partial] ->
          %{rows: columns} = Ecto.Adapters.SQL.query!(repo, "PRAGMA index_info(#{name})", [])

          normalized_name =
            case name do
              "sqlite_autoindex_jido_persistence_records_1" ->
                "jido_persistence_records_pkey"

              "sqlite_autoindex_jidoka_actors_1" ->
                "jidoka_actors_pkey"

              "sqlite_autoindex_jidoka_messages_1" ->
                "jidoka_messages_pkey"

              "sqlite_autoindex_jidoka_onboarding_states_1" ->
                "jidoka_onboarding_states_pkey"

              "sqlite_autoindex_jidoka_provider_credentials_1" ->
                "jidoka_provider_credentials_pkey"

              "sqlite_autoindex_jidoka_settings_1" ->
                "jidoka_settings_pkey"

              "sqlite_autoindex_jidoka_sessions_1" ->
                "jidoka_sessions_pkey"

              name ->
                name
            end

          {normalized_name, Enum.map(columns, fn [_position, _column_id, column] -> column end)}
        end)
      end)
      |> Map.new()

    Map.put(indexes, "jidoka_actor_events_pkey", ["id"])
  end

  defp sqlite_columns(repo) do
    [
      "jido_persistence_records",
      "jidoka_actor_events",
      "jidoka_actors",
      "jidoka_messages",
      "jidoka_onboarding_states",
      "jidoka_provider_credentials",
      "jidoka_settings",
      "jidoka_sessions"
    ]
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
    Map.new(tables, fn {table, columns} ->
      normalized =
        Enum.map(columns, fn {name, type, not_null, default, primary_key} ->
          {name, type, not_null, normalize_sqlite_default(default), primary_key}
        end)

      {table, Enum.sort(normalized)}
    end)
  end

  defp normalize_sqlite_default(nil), do: nil

  defp normalize_sqlite_default(default) do
    default
    |> String.trim()
    |> strip_default_parentheses()
    |> String.downcase()
  end

  defp strip_default_parentheses("(" <> rest) do
    if String.ends_with?(rest, ")") do
      rest
      |> String.slice(0, byte_size(rest) - 1)
      |> String.trim()
      |> strip_default_parentheses()
    else
      "(" <> rest
    end
  end

  defp strip_default_parentheses(default), do: default
end
