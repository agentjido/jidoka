defmodule Jidoka.Storage.Credentials.Credential do
  @moduledoc false

  alias Jidoka.Repo.Sqlite

  use Jidoka.Storage.Resource,
    domain: Jidoka.Storage.Credentials.Domain,
    extensions: [AshCloak]

  postgres do
    table "jidoka_storage_credentials"
    repo Jidoka.Repo.Postgres

    migration_types name: {:varchar, 255},
                    encrypted_access_key_id: :binary,
                    encrypted_secret_access_key: :binary,
                    encrypted_session_token: :binary
  end

  sqlite do
    table "jidoka_storage_credentials"
    repo &Sqlite.ash_repo/2

    migration_types name: {:varchar, 255},
                    encrypted_access_key_id: :binary,
                    encrypted_secret_access_key: :binary,
                    encrypted_session_token: :binary
  end

  cloak do
    vault Jidoka.Vault
    attributes [:access_key_id, :secret_access_key, :session_token]
  end

  actions do
    defaults [:read]

    create :put do
      accept [:name, :access_key_id, :secret_access_key, :session_token]
      upsert? true

      upsert_fields [
        :encrypted_access_key_id,
        :encrypted_secret_access_key,
        :encrypted_session_token
      ]
    end
  end

  attributes do
    attribute :name, :atom do
      allow_nil? false
      primary_key? true
      public? true
      constraints one_of: [:object_store]
    end

    attribute :access_key_id, :string do
      allow_nil? false
      public? true
      sensitive? true
      constraints min_length: 1, max_length: 1_024
    end

    attribute :secret_access_key, :string do
      allow_nil? false
      public? true
      sensitive? true
      constraints min_length: 1, max_length: 16_384
    end

    attribute :session_token, :string do
      public? true
      sensitive? true
      constraints min_length: 1, max_length: 16_384
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end
end
