defmodule Jidoka.Accounts.IdentityBinding do
  @moduledoc false

  alias Jidoka.Repo.Sqlite

  use Jidoka.Storage.Resource,
    domain: Jidoka.Accounts.Domain,
    extensions: [AshAuthentication.UserIdentity]

  user_identity do
    domain Jidoka.Accounts.Domain
    user_resource Jidoka.Accounts.User
    uid_attribute_name :subject
  end

  postgres do
    table "jidoka_identity_bindings"
    repo Jidoka.Repo.Postgres
    migration_types id: :uuid, user_id: {:varchar, 36}
    migration_defaults id: "nil", inserted_at: "nil"
  end

  sqlite do
    table "jidoka_identity_bindings"
    repo &Sqlite.ash_repo/2
    migration_types id: :uuid, user_id: {:varchar, 36}
  end

  actions do
    create :create do
      primary? true
      accept [:strategy, :subject, :user_id]
    end

    update :revoke do
      accept [:revoked_at]
    end
  end

  attributes do
    uuid_primary_key :id, writable?: true
    attribute :strategy, :string, allow_nil?: false, public?: true, constraints: [max_length: 128]
    attribute :subject, :string, allow_nil?: false, constraints: [max_length: 255]
    attribute :user_id, :string, allow_nil?: false, constraints: [max_length: 36]
    attribute :revoked_at, :utc_datetime_usec
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :user, Jidoka.Accounts.User do
      domain Jidoka.Accounts.Domain
      source_attribute :user_id
      attribute_type Ash.Type.String
      define_attribute? false
    end
  end

  identities do
    identity :unique_subject, [:strategy, :subject]
    identity :one_per_namespace, [:user_id, :strategy]
  end
end
