defmodule Jidoka.Storage.SchemaContractTest do
  use ExUnit.Case, async: false

  alias Jido.Persistence.Store, as: PersistenceStore
  alias Jidoka.Accounts.{Token, User}
  alias Jidoka.Accounts.Domain, as: AccountsDomain

  alias Jidoka.Agents.{
    Agent,
    AgentDeletion,
    AgentEvent,
    AgentOperation,
    AgentProvisioning,
    Schedule
  }

  alias Jidoka.Agents.Domain, as: AgentsDomain
  alias Jidoka.Inference.Credentials.ProviderCredential
  alias Jidoka.Inference.Credentials.Domain, as: CredentialsDomain
  alias Jidoka.Ingress.{Credential, Inbox, Item, LifecycleEntry}
  alias Jidoka.Ingress.Domain, as: IngressDomain
  alias Jidoka.Runs.{ApprovalRequest, BackgroundRun}
  alias Jidoka.Runs.Domain, as: RunsDomain
  alias Jidoka.Sessions.{Message, Session, SessionRequest}
  alias Jidoka.Sessions.Domain, as: SessionsDomain
  alias Jidoka.Settings.Setting
  alias Jidoka.Settings.Domain, as: SettingsDomain
  alias Jidoka.Storage.Credentials.Credential, as: StorageCredential
  alias Jidoka.Storage.Credentials.Domain, as: StorageCredentialsDomain
  alias JidokaTest.{AgentDocuments, AgentEctoSchema}
  alias JidokaTest.AgentFixture.Agent, as: EctoAgent
  alias JidokaTest.AgentFixture.AgentEvent, as: EctoAgentEvent

  setup do
    repo = Jidoka.Storage.repo()
    :ok = Jidoka.StorageCase.setup_sandbox(%{async: false})
    {:ok, repo: repo}
  end

  test "shared Agent resources use the selected data layer and final tables" do
    assert Ash.Domain.Info.resources(AgentsDomain) == [
             Agent,
             AgentDeletion,
             AgentEvent,
             AgentOperation,
             AgentProvisioning,
             Schedule
           ]

    assert Ash.DataLayer.data_layer(Agent) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(AgentDeletion) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(AgentEvent) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(AgentOperation) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(AgentProvisioning) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(Schedule) == Jidoka.Storage.data_layer()

    assert AshPostgres.DataLayer.Info.table(Agent) == "jidoka_agents"
    assert AshPostgres.DataLayer.Info.repo(Agent, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(Agent) == "jidoka_agents"
    assert AshSqlite.DataLayer.Info.repo(Agent) == Jidoka.Repo.Sqlite

    assert AshPostgres.DataLayer.Info.table(AgentDeletion) == "jidoka_agent_deletions"
    assert AshPostgres.DataLayer.Info.repo(AgentDeletion, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(AgentDeletion) == "jidoka_agent_deletions"
    assert AshSqlite.DataLayer.Info.repo(AgentDeletion) == Jidoka.Repo.Sqlite

    assert AshPostgres.DataLayer.Info.table(AgentOperation) == "jidoka_agent_operations"
    assert AshPostgres.DataLayer.Info.repo(AgentOperation, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(AgentOperation) == "jidoka_agent_operations"
    assert AshSqlite.DataLayer.Info.repo(AgentOperation) == Jidoka.Repo.Sqlite

    assert AshPostgres.DataLayer.Info.table(AgentProvisioning) ==
             "jidoka_agent_provisioning"

    assert AshPostgres.DataLayer.Info.repo(AgentProvisioning, :read) ==
             Jidoka.Repo.Postgres

    assert AshSqlite.DataLayer.Info.table(AgentProvisioning) == "jidoka_agent_provisioning"
    assert AshSqlite.DataLayer.Info.repo(AgentProvisioning) == Jidoka.Repo.Sqlite

    assert AshPostgres.DataLayer.Info.table(Schedule) == "jidoka_agent_schedules"
    assert AshPostgres.DataLayer.Info.repo(Schedule, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(Schedule) == "jidoka_agent_schedules"
    assert AshSqlite.DataLayer.Info.repo(Schedule) == Jidoka.Repo.Sqlite

    assert EctoAgent.__schema__(:source) == "jidoka_agents"
    assert EctoAgentEvent.__schema__(:source) == "jidoka_agent_events"
    assert ecto_columns(EctoAgent) == AgentEctoSchema.agent_columns()
    assert ecto_columns(EctoAgentEvent) == AgentEctoSchema.event_columns()

    assert AgentEvent
           |> Ash.Resource.Info.actions()
           |> Enum.map(& &1.type)
           |> Enum.sort() == [:create, :destroy, :read]
  end

  test "shared Session resources use the selected data layer and final tables" do
    assert Ash.Domain.Info.resources(SessionsDomain) == [Session, Message, SessionRequest]
    assert Ash.DataLayer.data_layer(Session) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(Message) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(SessionRequest) == Jidoka.Storage.data_layer()

    assert AshPostgres.DataLayer.Info.table(Session) == "jidoka_sessions"
    assert AshPostgres.DataLayer.Info.repo(Session, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(Session) == "jidoka_sessions"
    assert AshSqlite.DataLayer.Info.repo(Session) == Jidoka.Repo.Sqlite

    assert AshPostgres.DataLayer.Info.table(Message) == "jidoka_messages"
    assert AshPostgres.DataLayer.Info.repo(Message, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(Message) == "jidoka_messages"
    assert AshSqlite.DataLayer.Info.repo(Message) == Jidoka.Repo.Sqlite

    assert AshPostgres.DataLayer.Info.table(SessionRequest) == "jidoka_session_requests"
    assert AshPostgres.DataLayer.Info.repo(SessionRequest, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(SessionRequest) == "jidoka_session_requests"
    assert AshSqlite.DataLayer.Info.repo(SessionRequest) == Jidoka.Repo.Sqlite
  end

  test "the Ingress domain owns all durable Inbox resources" do
    assert Ash.Domain.Info.resources(IngressDomain) == [
             Inbox,
             Item,
             Credential,
             LifecycleEntry
           ]

    for {resource, table} <- [
          {Inbox, "jidoka_ingress_inboxes"},
          {Item, "jidoka_ingress_items"},
          {Credential, "jidoka_ingress_credentials"},
          {LifecycleEntry, "jidoka_ingress_lifecycle_entries"}
        ] do
      assert Ash.DataLayer.data_layer(resource) == Jidoka.Storage.data_layer()
      assert AshPostgres.DataLayer.Info.table(resource) == table
      assert AshPostgres.DataLayer.Info.repo(resource, :read) == Jidoka.Repo.Postgres
      assert AshSqlite.DataLayer.Info.table(resource) == table
      assert AshSqlite.DataLayer.Info.repo(resource) == Jidoka.Repo.Sqlite
    end

    assert Ash.Resource.Info.attribute(Credential, :token_hash).sensitive?
    assert Ash.Resource.Info.primary_key(Inbox) == [:agent_id]

    assert Ash.Resource.Info.identities(Item)
           |> Enum.map(&{&1.name, &1.keys}) ==
             [{:signal_identity, [:agent_id, :signal_source, :signal_id]}]
  end

  test "the Runs domain owns product state but not Jido continuation state" do
    assert Ash.Domain.Info.resources(RunsDomain) == [BackgroundRun, ApprovalRequest]
    assert Ash.DataLayer.data_layer(BackgroundRun) == Jidoka.Storage.data_layer()
    assert Ash.DataLayer.data_layer(ApprovalRequest) == Jidoka.Storage.data_layer()
    assert AshPostgres.DataLayer.Info.table(BackgroundRun) == "jidoka_background_runs"
    assert AshPostgres.DataLayer.Info.repo(BackgroundRun, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(BackgroundRun) == "jidoka_background_runs"
    assert AshSqlite.DataLayer.Info.repo(BackgroundRun) == Jidoka.Repo.Sqlite
    assert AshPostgres.DataLayer.Info.table(ApprovalRequest) == "jidoka_run_approvals"
    assert AshPostgres.DataLayer.Info.repo(ApprovalRequest, :read) == Jidoka.Repo.Postgres
    assert AshSqlite.DataLayer.Info.table(ApprovalRequest) == "jidoka_run_approvals"
    assert AshSqlite.DataLayer.Info.repo(ApprovalRequest) == Jidoka.Repo.Sqlite

    attributes = BackgroundRun |> Ash.Resource.Info.attributes() |> Enum.map(& &1.name)
    assert :jido_run_id in attributes
    refute :checkpoint in attributes
    refute :continuation in attributes
    refute :execution in attributes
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

  test "the storage credential resource uses the selected encrypted data layer" do
    assert Ash.Domain.Info.resources(StorageCredentialsDomain) == [StorageCredential]
    assert Ash.DataLayer.data_layer(StorageCredential) == Jidoka.Storage.data_layer()

    assert AshPostgres.DataLayer.Info.table(StorageCredential) ==
             "jidoka_storage_credentials"

    assert AshSqlite.DataLayer.Info.table(StorageCredential) ==
             "jidoka_storage_credentials"

    assert Ash.Resource.Info.attribute(StorageCredential, :encrypted_access_key_id).sensitive?
    assert Ash.Resource.Info.attribute(StorageCredential, :encrypted_secret_access_key).sensitive?
    assert Ash.Resource.Info.attribute(StorageCredential, :encrypted_session_token).sensitive?
    assert Ash.Resource.Info.calculation(StorageCredential, :access_key_id).sensitive?
    assert Ash.Resource.Info.calculation(StorageCredential, :secret_access_key).sensitive?
    assert Ash.Resource.Info.calculation(StorageCredential, :session_token).sensitive?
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

  test "Ecto and Ash round-trip the same final Agent values", %{repo: repo} do
    ash_id = "ash-round-trip"
    document = AgentDocuments.greeter(ash_id, "Ash round trip")

    assert {:ok, %Agent{id: ^ash_id, activation: :eager}} =
             Agent
             |> Ash.Changeset.for_create(:create, resource_attributes(document, :eager))
             |> Ash.create(domain: AgentsDomain)

    assert %EctoAgent{
             id: ^ash_id,
             activation: :eager,
             enabled: false,
             definition: definition,
             initial_state: initial_state
           } = ecto_agent = repo.get!(EctoAgent, ash_id)

    assert definition == Map.drop(document, ["id", "name", "description", "initial_state"])
    assert initial_state == document["initial_state"]

    assert {:ok, %EctoAgent{enabled: true, stream_version: 2, definition_version: 1}} =
             ecto_agent |> EctoAgent.enable_changeset() |> repo.update()

    assert {:ok, %Agent{enabled: true, stream_version: 2, definition_version: 1}} =
             Ash.get(Agent, ash_id, domain: AgentsDomain)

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
             |> Ash.create(domain: AgentsDomain)

    assert is_integer(event_id)
    assert repo.get!(EctoAgentEvent, event_id).data == %{"definition" => document}

    ecto_id = "ecto-round-trip"
    ecto_document = AgentDocuments.greeter(ecto_id, "Ecto round trip")

    assert {:ok, %EctoAgent{id: ^ecto_id}} =
             ecto_document
             |> resource_attributes(:lazy)
             |> EctoAgent.create_changeset()
             |> repo.insert()

    assert {:ok, %Agent{id: ^ecto_id, activation: :lazy, enabled: false}} =
             Ash.get(Agent, ecto_id, domain: AgentsDomain)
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
    persistence = Jidoka.Storage.checkpoint_adapter()

    assert :ok = PersistenceStore.compare_and_swap(persistence, key, :not_found, value)
    assert {:ok, ^value, {:token, token}} = PersistenceStore.read(persistence, key)

    next_value = <<255, 0, 8, 9>>

    assert :ok =
             PersistenceStore.compare_and_swap(persistence, key, {:token, token}, next_value)

    assert {:ok, ^next_value, {:token, _token}} = PersistenceStore.read(persistence, key)
  end

  test "the selected database rejects invalid Agent version and readiness values", %{repo: repo} do
    document = AgentDocuments.greeter("database-constraints", "Database constraints")

    assert {:ok, %EctoAgent{}} =
             document
             |> resource_attributes(:lazy)
             |> EctoAgent.create_changeset()
             |> repo.insert()

    assert_constraint_error(
      repo,
      "UPDATE jidoka_agents SET stream_version = 0 WHERE id = 'database-constraints'"
    )

    assert_constraint_error(
      repo,
      "UPDATE jidoka_agents SET definition_version = 0 WHERE id = 'database-constraints'"
    )

    assert_constraint_error(
      repo,
      "UPDATE jidoka_agents SET definition_status = 'unknown' WHERE id = 'database-constraints'"
    )

    assert_constraint_error(
      repo,
      "UPDATE jidoka_agents SET definition_status = 'reset_pending', enabled = true WHERE id = 'database-constraints'"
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
             "jidoka_agent_deletions",
             "jidoka_agent_events",
             "jidoka_agent_operations",
             "jidoka_agent_provisioning",
             "jidoka_agent_schedules",
             "jidoka_agents",
             "jidoka_auth_tokens",
             "jidoka_background_runs",
             "jidoka_chat_agent_bindings",
             "jidoka_chat_messages",
             "jidoka_chat_rooms",
             "jidoka_ingress_credentials",
             "jidoka_ingress_inboxes",
             "jidoka_ingress_items",
             "jidoka_ingress_lifecycle_entries",
             "jidoka_messages",
             "jidoka_provider_credentials",
             "jidoka_run_approvals",
             "jidoka_session_requests",
             "jidoka_sessions",
             "jidoka_settings",
             "jidoka_storage_credentials",
             "jidoka_users"
           ]

    assert postgres_columns(repo) == AgentEctoSchema.postgres_columns()
    assert postgres_indexes(repo) == AgentEctoSchema.index_columns()

    assert %{rows: rows} =
             Ecto.Adapters.SQL.query!(
               repo,
               """
               SELECT conname, pg_get_constraintdef(oid)
               FROM pg_constraint
               WHERE conname LIKE 'jidoka_agents_%'
                 AND contype = 'c'
               ORDER BY conname
               """,
               []
             )

    constraints = Map.new(rows, fn [name, definition] -> {name, definition} end)
    assert constraints["jidoka_agents_activation"] =~ "activation"
    assert constraints["jidoka_agents_stream_version_positive"] =~ "stream_version > 0"

    assert constraints["jidoka_agents_definition_version_positive"] =~
             "definition_version > 0"

    assert constraints["jidoka_agents_definition_status"] =~ "reset_pending"
    assert constraints["jidoka_agents_pending_disabled"] =~ "enabled"

    assert %{rows: schedule_rows} =
             Ecto.Adapters.SQL.query!(
               repo,
               """
               SELECT conname, pg_get_constraintdef(oid)
               FROM pg_constraint
               WHERE conname LIKE 'jidoka_agent_schedules_%'
                 AND contype = 'c'
               ORDER BY conname
               """,
               []
             )

    schedule_constraints = Map.new(schedule_rows, fn [name, definition] -> {name, definition} end)

    assert schedule_constraints["jidoka_agent_schedules_delivery_status"] =~
             "delivery_status"

    assert schedule_constraints["jidoka_agent_schedules_failed_terminal"] =~
             "last_failure_code"

    assert schedule_constraints["jidoka_agent_schedules_lease_state"] =~
             "lease_expires_at IS NOT NULL"

    assert %{
             rows: [
               [202_610_311_432_50],
               [202_610_312_219_34],
               [202_610_312_335_12],
               [202_611_141_748_05],
               [202_611_141_858_20],
               [202_611_141_937_23],
               [202_611_141_942_27],
               [202_611_141_945_29],
               [202_611_142_028_11],
               [202_611_142_042_54],
               [202_611_142_059_25]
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
             "jidoka_agent_deletions",
             "jidoka_agent_events",
             "jidoka_agent_operations",
             "jidoka_agent_provisioning",
             "jidoka_agent_schedules",
             "jidoka_agents",
             "jidoka_auth_tokens",
             "jidoka_background_runs",
             "jidoka_chat_agent_bindings",
             "jidoka_chat_messages",
             "jidoka_chat_rooms",
             "jidoka_ingress_credentials",
             "jidoka_ingress_inboxes",
             "jidoka_ingress_items",
             "jidoka_ingress_lifecycle_entries",
             "jidoka_messages",
             "jidoka_provider_credentials",
             "jidoka_run_approvals",
             "jidoka_session_requests",
             "jidoka_sessions",
             "jidoka_settings",
             "jidoka_storage_credentials",
             "jidoka_users"
           ]

    assert sqlite_indexes(repo) == AgentEctoSchema.index_columns()

    assert normalize_columns(sqlite_columns(repo)) ==
             normalize_columns(AgentEctoSchema.sqlite_columns())

    assert %{rows: [[sql]]} =
             Ecto.Adapters.SQL.query!(
               repo,
               "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'jidoka_agents'",
               []
             )

    assert sql =~ "jidoka_agents_activation"
    assert sql =~ "activation IN ('eager', 'lazy')"
    assert sql =~ "jidoka_agents_stream_version_positive"
    assert sql =~ "stream_version > 0"
    assert sql =~ "jidoka_agents_definition_version_positive"
    assert sql =~ "definition_version > 0"
    assert sql =~ "jidoka_agents_definition_status"
    assert sql =~ "definition_status IN ('ready', 'reset_pending')"
    assert sql =~ "jidoka_agents_pending_disabled"
    assert sql =~ "definition_status <> 'reset_pending' OR enabled = false"

    assert %{rows: [[provisioning_sql]]} =
             Ecto.Adapters.SQL.query!(
               repo,
               "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'jidoka_agent_provisioning'",
               []
             )

    assert provisioning_sql =~ "jidoka_agent_provisioning_status"
    assert provisioning_sql =~ "status IN ('pending', 'ready')"

    assert %{rows: [[schedule_sql]]} =
             Ecto.Adapters.SQL.query!(
               repo,
               "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'jidoka_agent_schedules'",
               []
             )

    assert schedule_sql =~ "jidoka_agent_schedules_delivery_state"
    assert schedule_sql =~ "delivery_status IN ('active', 'failed')"
    assert schedule_sql =~ "last_failure_code IS NOT NULL"

    assert %{rows: [[background_run_sql]]} =
             Ecto.Adapters.SQL.query!(
               repo,
               "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'jidoka_background_runs'",
               []
             )

    assert background_run_sql =~ "jidoka_background_runs_workflow_kind"
    assert background_run_sql =~ "timer_delivery"

    assert %{rows: trigger_rows} =
             Ecto.Adapters.SQL.query!(
               repo,
               """
               SELECT name, sql
               FROM sqlite_master
               WHERE type = 'trigger'
                 AND name LIKE 'jidoka_agent_schedules_lease_state_%'
               ORDER BY name
               """,
               []
             )

    triggers = Map.new(trigger_rows, fn [name, definition] -> {name, definition} end)

    assert triggers["jidoka_agent_schedules_lease_state_insert"] =~
             "NEW.lease_owner IS NOT NULL"

    assert triggers["jidoka_agent_schedules_lease_state_update"] =~
             "NEW.lease_expires_at IS NOT NULL"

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
               [202_610_311_432_57],
               [202_610_312_219_25],
               [202_610_312_335_24],
               [202_611_141_748_10],
               [202_611_141_858_14],
               [202_611_141_937_14],
               [202_611_141_942_17],
               [202_611_141_945_18],
               [202_611_142_028_01],
               [202_611_142_042_44],
               [202_611_142_059_21],
               [202_611_142_113_26]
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
          AND table_name IN ('jidoka_agents', 'jidoka_agent_deletions', 'jidoka_agent_events', 'jidoka_agent_operations', 'jidoka_agent_provisioning', 'jidoka_agent_schedules', 'jidoka_background_runs', 'jidoka_messages', 'jidoka_provider_credentials', 'jidoka_run_approvals', 'jidoka_session_requests', 'jidoka_sessions', 'jidoka_settings', 'jidoka_storage_credentials', 'jido_persistence_records')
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
  defp normalize_postgres_default("'active'::character varying"), do: :active
  defp normalize_postgres_default("'open'::character varying"), do: :open
  defp normalize_postgres_default("'New conversation'::text"), do: :new_conversation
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
          AND tablename IN ('jidoka_agents', 'jidoka_agent_deletions', 'jidoka_agent_events', 'jidoka_agent_operations', 'jidoka_agent_provisioning', 'jidoka_agent_schedules', 'jidoka_background_runs', 'jidoka_messages', 'jidoka_provider_credentials', 'jidoka_run_approvals', 'jidoka_session_requests', 'jidoka_sessions', 'jidoka_settings', 'jidoka_storage_credentials', 'jido_persistence_records')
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
        "jidoka_agent_deletions",
        "jidoka_agent_events",
        "jidoka_agent_operations",
        "jidoka_agent_provisioning",
        "jidoka_agent_schedules",
        "jidoka_agents",
        "jidoka_background_runs",
        "jidoka_messages",
        "jidoka_provider_credentials",
        "jidoka_run_approvals",
        "jidoka_session_requests",
        "jidoka_storage_credentials",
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

              "sqlite_autoindex_jidoka_agents_1" ->
                "jidoka_agents_pkey"

              "sqlite_autoindex_jidoka_agent_deletions_1" ->
                "jidoka_agent_deletions_pkey"

              "sqlite_autoindex_jidoka_agent_operations_1" ->
                "jidoka_agent_operations_pkey"

              "sqlite_autoindex_jidoka_agent_provisioning_1" ->
                "jidoka_agent_provisioning_pkey"

              "sqlite_autoindex_jidoka_agent_schedules_1" ->
                "jidoka_agent_schedules_pkey"

              "sqlite_autoindex_jidoka_background_runs_1" ->
                "jidoka_background_runs_pkey"

              "sqlite_autoindex_jidoka_messages_1" ->
                "jidoka_messages_pkey"

              "sqlite_autoindex_jidoka_provider_credentials_1" ->
                "jidoka_provider_credentials_pkey"

              "sqlite_autoindex_jidoka_run_approvals_1" ->
                "jidoka_run_approvals_pkey"

              "sqlite_autoindex_jidoka_session_requests_1" ->
                "jidoka_session_requests_pkey"

              "sqlite_autoindex_jidoka_storage_credentials_1" ->
                "jidoka_storage_credentials_pkey"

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

    Map.put(indexes, "jidoka_agent_events_pkey", ["id"])
  end

  defp sqlite_columns(repo) do
    [
      "jido_persistence_records",
      "jidoka_agent_deletions",
      "jidoka_agent_events",
      "jidoka_agent_operations",
      "jidoka_agent_provisioning",
      "jidoka_agent_schedules",
      "jidoka_agents",
      "jidoka_background_runs",
      "jidoka_messages",
      "jidoka_provider_credentials",
      "jidoka_run_approvals",
      "jidoka_session_requests",
      "jidoka_storage_credentials",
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
