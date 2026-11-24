defmodule Jidoka.Runtime.Sessions.Session do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Runtime.Sessions.Domain

  postgres do
    table "jidoka_sessions"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 255},
                    agent_id: {:varchar, 255},
                    agent_stream_version: :integer,
                    agent_definition_version: :integer,
                    status: {:varchar, 255},
                    last_message_at_ms: :bigint,
                    revision: :integer

    migration_defaults title: ~s("New conversation"),
                       status: ~s("open"),
                       last_message_at_ms: "0",
                       inserted_at: "nil",
                       updated_at: "nil"

    custom_indexes do
      index [:agent_id, :updated_at], name: "jidoka_sessions_agent_activity_index"

      index [:agent_id, :agent_definition_version],
        name: "jidoka_sessions_agent_definition_index"
    end

    check_constraints do
      check_constraint :status, "jidoka_sessions_status", check: "status IN ('open', 'closed')"

      check_constraint :last_message_at_ms, "jidoka_sessions_last_message_at_nonnegative",
        check: "last_message_at_ms >= 0"

      check_constraint :agent_stream_version, "jidoka_sessions_agent_stream_version_positive",
        check: "agent_stream_version > 0"

      check_constraint :agent_definition_version,
                       "jidoka_sessions_agent_definition_version_positive",
                       check: "agent_definition_version > 0"

      check_constraint :closed_at, "jidoka_sessions_closed_at_status",
        check:
          "(status = 'open' AND closed_at IS NULL) OR " <>
            "(status = 'closed' AND closed_at IS NOT NULL)"
    end
  end

  sqlite do
    table "jidoka_sessions"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 255},
                    agent_id: {:varchar, 255},
                    agent_stream_version: :integer,
                    agent_definition_version: :integer,
                    status: {:varchar, 255},
                    last_message_at_ms: :bigint,
                    revision: :integer

    migration_defaults title: ~s("New conversation"),
                       status: ~s("open"),
                       agent_stream_version: "1",
                       agent_definition_version: "1",
                       last_message_at_ms: "0",
                       inserted_at: "nil",
                       updated_at: "nil"

    custom_indexes do
      index [:agent_id, :updated_at], name: "jidoka_sessions_agent_activity_index"

      index [:agent_id, :agent_definition_version],
        name: "jidoka_sessions_agent_definition_index"
    end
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
        :id,
        :agent_id,
        :agent_stream_version,
        :agent_definition_version,
        :title,
        :status,
        :metadata,
        :last_message_at_ms,
        :document,
        :revision
      ]
    end

    update :record_activity do
      public? false
      require_atomic? false
      atomic_upgrade? false
      accept [:title, :last_message_at_ms, :document, :revision]
    end

    update :close do
      public? false
      require_atomic? false
      atomic_upgrade? false
      accept [:document, :revision]
      change set_attribute(:status, :closed)
      change set_attribute(:closed_at, &DateTime.utc_now/0)
    end

    destroy :destroy do
      primary? true
      public? false
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil? false
      primary_key? true
      constraints max_length: 255, match: ~r/^session_[A-Za-z0-9_-]+$/
    end

    attribute :agent_id, :string do
      allow_nil? false
      constraints max_length: 64
    end

    attribute :agent_stream_version, :integer do
      allow_nil? false
      constraints min: 1
    end

    attribute :agent_definition_version, :integer do
      allow_nil? false
      constraints min: 1
    end

    attribute :title, :string do
      allow_nil? false
      default "New conversation"
      constraints max_length: 200
    end

    attribute :status, :atom do
      allow_nil? false
      default :open
      constraints one_of: [:open, :closed]
    end

    attribute :metadata, :map, allow_nil?: false, default: %{}
    attribute :document, :map
    attribute :revision, :integer

    attribute :last_message_at_ms, :integer do
      allow_nil? false
      default 0
      constraints min: 0
    end

    attribute :closed_at, :utc_datetime_usec do
      writable? false
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end
end
