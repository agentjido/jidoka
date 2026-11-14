defmodule Jidoka.Agents.AgentDeletion do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Agents.Domain

  @states [:blocking, :inactive, :runtime_deleted, :completed]

  postgres do
    table "jidoka_agent_deletions"
    repo Jidoka.Repo.Postgres

    migration_types agent_id: {:varchar, 64},
                    state: {:varchar, 255},
                    definition_fingerprint: {:varchar, 64},
                    last_stream_version: :integer,
                    last_definition_version: :integer

    migration_defaults state: ~s("blocking"), inserted_at: "nil", updated_at: "nil"

    check_constraints do
      check_constraint :state, "jidoka_agent_deletions_state",
        check: "state IN ('blocking', 'inactive', 'runtime_deleted', 'completed')"

      check_constraint :last_stream_version, "jidoka_agent_deletions_stream_version_positive",
        check: "last_stream_version > 0"

      check_constraint :last_definition_version,
                       "jidoka_agent_deletions_definition_version_positive",
                       check: "last_definition_version > 0"

      check_constraint :state, "jidoka_agent_deletions_timestamps",
        check:
          "(state IN ('blocking', 'inactive') AND runtime_deleted_at IS NULL AND deleted_at IS NULL) OR " <>
            "(state = 'runtime_deleted' AND runtime_deleted_at IS NOT NULL AND deleted_at IS NULL) OR " <>
            "(state = 'completed' AND runtime_deleted_at IS NOT NULL AND deleted_at IS NOT NULL)"
    end
  end

  sqlite do
    table "jidoka_agent_deletions"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types agent_id: {:varchar, 64},
                    state: {:varchar, 255},
                    definition_fingerprint: {:varchar, 64},
                    last_stream_version: :integer,
                    last_definition_version: :integer

    migration_defaults state: ~s("blocking"), inserted_at: "nil", updated_at: "nil"
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :create do
      primary? true
      public? false

      accept [
        :agent_id,
        :state,
        :definition_fingerprint,
        :last_stream_version,
        :last_definition_version
      ]
    end

    update :update do
      primary? true
      public? false
      accept [:state, :runtime_deleted_at, :deleted_at]
    end
  end

  attributes do
    attribute :agent_id, :string do
      allow_nil? false
      primary_key? true
      constraints max_length: 64, match: ~r/^[a-z][a-z0-9_-]*$/
    end

    attribute :state, :atom do
      allow_nil? false
      default :blocking
      constraints one_of: @states
    end

    attribute :definition_fingerprint, :string do
      allow_nil? false
      constraints min_length: 64, max_length: 64, match: ~r/^[0-9a-f]{64}$/
    end

    attribute :last_stream_version, :integer do
      allow_nil? false
      constraints min: 1
    end

    attribute :last_definition_version, :integer do
      allow_nil? false
      constraints min: 1
    end

    attribute :runtime_deleted_at, :utc_datetime_usec
    attribute :deleted_at, :utc_datetime_usec
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end
end
