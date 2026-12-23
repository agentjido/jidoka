defmodule Jidoka.Storage.SchemaMetadataTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jidoka.Accounts.Domain, as: AccountsDomain
  alias Jidoka.Accounts.{IdentityBinding, LinkCredential, Token, User}

  alias Jidoka.Agents.{Domain, Revision}
  alias Jidoka.Inference.Credentials.{Account, ProviderCredential}
  alias Jidoka.Inference.Credentials.Domain, as: CredentialsDomain
  alias Jidoka.Settings.Domain, as: SettingsDomain
  alias Jidoka.Settings.Setting
  alias Jidoka.Storage.Credentials.Credential, as: StorageCredential
  alias Jidoka.Storage.Credentials.Domain, as: StorageCredentialsDomain

  test "the Agent revision resource uses the selected data layer" do
    assert Ash.Domain.Info.resources(Domain) == [Revision]
    assert Ash.Resource.Info.primary_key(Revision) == [:agent_id, :version]
    assert Ash.Resource.Info.data_layer(Revision) == Jidoka.Storage.data_layer()
    assert AshPostgres.DataLayer.Info.table(Revision) == "jidoka_agent_revision"
    assert AshSqlite.DataLayer.Info.table(Revision) == "jidoka_agent_revision"
  end

  test "the Runtime index uses the compiled data layer and keeps the binding private" do
    resource = Jidoka.Runtime.Work
    assert Ash.Domain.Info.resources(Jidoka.Runtime.Domain) == [resource]
    assert Ash.Resource.Info.primary_key(resource) == [:agent_id]
    assert Ash.Resource.Info.data_layer(resource) == Jidoka.Storage.data_layer()
    assert AshPostgres.DataLayer.Info.table(resource) == "jidoka_runtime_work"
    assert AshSqlite.DataLayer.Info.table(resource) == "jidoka_runtime_work"
    assert Ash.Resource.Info.attribute(resource, :binding_digest).sensitive?
  end

  test "provider credentials and owner accounts encrypt keys on both targets" do
    assert Ash.Domain.Info.resources(CredentialsDomain) == [Account, ProviderCredential]

    for {resource, table} <- [
          {Account, "jidoka_inference_connections"},
          {ProviderCredential, "jidoka_provider_credentials"}
        ] do
      assert Ash.DataLayer.data_layer(resource) == Jidoka.Storage.data_layer()
      assert AshPostgres.DataLayer.Info.table(resource) == table
      assert AshSqlite.DataLayer.Info.table(resource) == table
      assert Ash.Resource.Info.attribute(resource, :encrypted_api_key).sensitive?
      assert Ash.Resource.Info.calculation(resource, :api_key).sensitive?
    end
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

  test "the settings write action updates only the value and audit fields" do
    action = Ash.Resource.Info.action(Setting, :put)
    assert action.upsert?
    assert action.upsert_identity == :unique_scope_key
    assert action.upsert_fields == [:value, :schema_version, :updated_by]
    refute Ash.Resource.Info.action(Setting, :replace)
  end
end
