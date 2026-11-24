defmodule Jidoka.Runtime.Ingress.Credential do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Runtime.Ingress.Domain

  postgres do
    table "jidoka_ingress_credentials"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 255},
                    agent_id: {:varchar, 255},
                    token_prefix: {:varchar, 255}

    migration_defaults inserted_at: "nil", updated_at: "nil"
    identity_index_names token_hash: "jidoka_ingress_credentials_token_hash_index"

    custom_indexes do
      index [:agent_id, :revoked_at],
        name: "jidoka_ingress_credentials_agent_active_index"
    end

    references do
      reference :inbox, on_delete: :delete
    end
  end

  sqlite do
    table "jidoka_ingress_credentials"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 255},
                    agent_id: {:varchar, 255},
                    token_prefix: {:varchar, 255}

    migration_defaults inserted_at: "nil", updated_at: "nil"
    identity_index_names token_hash: "jidoka_ingress_credentials_token_hash_index"

    custom_indexes do
      index [:agent_id, :revoked_at],
        name: "jidoka_ingress_credentials_agent_active_index"
    end

    references do
      reference :inbox, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [:id, :agent_id, :token_hash, :token_prefix]
    end

    update :update do
      accept [:last_used_at, :revoked_at]
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil? false
      primary_key? true
      constraints max_length: 255
    end

    attribute :agent_id, :string, allow_nil?: false
    attribute :token_hash, :binary, allow_nil?: false, sensitive?: true
    attribute :token_prefix, :string, allow_nil?: false, constraints: [max_length: 255]
    attribute :last_used_at, :utc_datetime_usec
    attribute :revoked_at, :utc_datetime_usec
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  identities do
    identity :token_hash, [:token_hash]
  end

  relationships do
    belongs_to :inbox, Jidoka.Runtime.Ingress.Inbox do
      source_attribute :agent_id
      destination_attribute :agent_id
      define_attribute? false
      allow_nil? false
    end
  end
end
