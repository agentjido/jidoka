defmodule Jidoka.Settings.Setting do
  @moduledoc false

  alias Jidoka.Repo.Sqlite

  use Jidoka.Storage.Resource,
    domain: Jidoka.Settings.Domain,
    authorizers: [Ash.Policy.Authorizer]

  @scope_types [:system, :user]

  postgres do
    table "jidoka_settings"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 36},
                    scope_type: {:varchar, 32},
                    scope_id: {:varchar, 255},
                    key: {:varchar, 255},
                    updated_by: {:varchar, 255}

    migration_defaults schema_version: "1",
                       inserted_at: "nil",
                       updated_at: "nil"

    check_constraints do
      check_constraint :scope_type, "jidoka_settings_scope_type",
        check: "scope_type IN ('system', 'user')"

      check_constraint :schema_version, "jidoka_settings_schema_version_positive",
        check: "schema_version > 0"
    end
  end

  sqlite do
    table "jidoka_settings"
    repo &Sqlite.ash_repo/2

    migration_types id: {:varchar, 36},
                    scope_type: {:varchar, 32},
                    scope_id: {:varchar, 255},
                    key: {:varchar, 255},
                    updated_by: {:varchar, 255}

    migration_defaults schema_version: "1",
                       inserted_at: "nil",
                       updated_at: "nil"
  end

  actions do
    defaults [:read, :destroy]

    create :put do
      accept [:scope_type, :scope_id, :key, :value, :schema_version, :updated_by]
      upsert? true
      upsert_identity :unique_scope_key
      upsert_fields [:value, :schema_version, :updated_by]
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil? false
      primary_key? true
      default fn -> Ecto.UUID.generate() end
      constraints max_length: 36
    end

    attribute :scope_type, :atom do
      allow_nil? false
      public? true
      constraints one_of: @scope_types
    end

    attribute :scope_id, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 255
    end

    attribute :key, :string do
      allow_nil? false
      public? true

      constraints min_length: 1,
                  max_length: 255,
                  match: ~r/^[a-z][a-z0-9]*(?:[._-][a-z0-9]+)*$/
    end

    attribute :value, :map, allow_nil?: false, public?: true

    attribute :schema_version, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 1
    end

    attribute :updated_by, :string do
      public? true
      constraints min_length: 1, max_length: 255
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  identities do
    identity :unique_scope_key, [:scope_type, :scope_id, :key]
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end
end
