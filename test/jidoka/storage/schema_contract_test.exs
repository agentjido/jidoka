defmodule Jidoka.Storage.SchemaContractTest do
  use ExUnit.Case, async: false

  alias Jido.Persistence.Store, as: PersistenceStore
  alias Jidoka.Accounts.{IdentityBinding, LinkCredential, Token, User}
  alias Jidoka.Accounts.Domain, as: AccountsDomain

  alias Jidoka.Agents.{Domain, Revision}
  alias Jidoka.Inference.Credentials.ProviderCredential
  alias Jidoka.Inference.Credentials.Domain, as: CredentialsDomain
  alias Jidoka.Settings.Setting
  alias Jidoka.Settings.Domain, as: SettingsDomain
  alias Jidoka.Storage.Credentials.Credential, as: StorageCredential
  alias Jidoka.Storage.Credentials.Domain, as: StorageCredentialsDomain

  setup do
    repo = Jidoka.Storage.repo()
    :ok = Jidoka.StorageCase.setup_sandbox(%{async: false})
    {:ok, repo: repo}
  end

  test "the Agent revision resource uses the selected data layer" do
    assert Ash.Domain.Info.resources(Domain) == [Revision]
    assert Ash.Resource.Info.primary_key(Revision) == [:agent_id, :version]
    assert Ash.Resource.Info.data_layer(Revision) == Jidoka.Storage.data_layer()
    assert AshPostgres.DataLayer.Info.table(Revision) == "jidoka_agent_revision"
    assert AshSqlite.DataLayer.Info.table(Revision) == "jidoka_agent_revision"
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

  test "authentication resources use the selected data layer and final tables" do
    tables = [
      {User, "jidoka_users"},
      {Token, "jidoka_auth_tokens"},
      {IdentityBinding, "jidoka_identity_bindings"},
      {LinkCredential, "jidoka_link_credentials"}
    ]

    assert Ash.Domain.Info.resources(AccountsDomain) == Keyword.keys(tables)

    for {resource, table} <- tables do
      assert Ash.DataLayer.data_layer(resource) == Jidoka.Storage.data_layer()
      assert AshPostgres.DataLayer.Info.table(resource) == table
      assert AshSqlite.DataLayer.Info.table(resource) == table
    end
  end

  test "the selected database keeps the table, index, ledger, and checkpoint contract", %{
    repo: repo
  } do
    assert {:ok, catalog} =
             Jidoka.Release.Schema.catalog(
               repo,
               &Ecto.Adapters.SQL.query/3,
               Jidoka.Storage.target()
             )

    assert :ok = Jidoka.Release.Schema.validate(catalog, Jidoka.Storage.target(), :current)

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

  test "the selected database rejects invalid revision versions", %{repo: repo} do
    assert {:error, _} =
             Ecto.Adapters.SQL.query(
               repo,
               """
               INSERT INTO jidoka_agent_revision
                 (agent_id, version, document, inserted_at)
               VALUES ('invalid', 0, '{}', CURRENT_TIMESTAMP)
               """,
               []
             )
  end
end
