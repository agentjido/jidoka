defmodule Jidoka.Accounts.LinkCredential do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Accounts.Domain

  alias Jidoka.Repo.Sqlite

  postgres do
    table "jidoka_link_credentials"
    repo Jidoka.Repo.Postgres
    migration_types id: :uuid, binding_id: :uuid, owner_id: {:varchar, 36}
    migration_defaults id: "nil", inserted_at: "nil"

    custom_indexes do
      index [:owner_id]
    end
  end

  sqlite do
    table "jidoka_link_credentials"
    repo &Sqlite.ash_repo/2
    migration_types id: :uuid, binding_id: :uuid, owner_id: {:varchar, 36}

    custom_indexes do
      index [:owner_id]
    end
  end

  actions do
    defaults [
      :read,
      create: [:id, :owner_id, :binding_id, :label, :transport, :grants, :digest, :expires_at]
    ]

    update :revoke do
      accept [:revoked_at]
    end
  end

  attributes do
    uuid_primary_key :id, writable?: true
    attribute :owner_id, :string, allow_nil?: false, constraints: [max_length: 36]
    attribute :binding_id, :uuid
    attribute :label, :string, allow_nil?: false, constraints: [max_length: 100]
    attribute :transport, :string, allow_nil?: false, constraints: [match: ~r/\A(mcp|a2a|link)\z/]
    attribute :grants, :map, allow_nil?: false
    attribute :digest, :binary, allow_nil?: false, sensitive?: true
    attribute :expires_at, :utc_datetime_usec, allow_nil?: false
    attribute :revoked_at, :utc_datetime_usec
    create_timestamp :inserted_at
  end
end
