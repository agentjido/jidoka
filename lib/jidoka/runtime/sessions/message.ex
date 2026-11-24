defmodule Jidoka.Runtime.Sessions.Message do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Runtime.Sessions.Domain

  postgres do
    table "jidoka_messages"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 255},
                    session_id: {:varchar, 255},
                    position: :integer,
                    role: {:varchar, 255},
                    request_id: {:varchar, 255},
                    run_id: {:varchar, 255},
                    status: {:varchar, 255},
                    occurred_at_ms: :bigint

    migration_defaults inserted_at: "nil"
    identity_index_names session_position: "jidoka_messages_session_position_index"

    custom_indexes do
      index [:session_id, :request_id], name: "jidoka_messages_session_request_index"
    end

    check_constraints do
      check_constraint :position, "jidoka_messages_position_nonnegative", check: "position >= 0"

      check_constraint :role, "jidoka_messages_role",
        check: "role IN ('system', 'user', 'assistant', 'tool')"

      check_constraint :status, "jidoka_messages_status",
        check: "status IN ('completed', 'blocked', 'failed')"

      check_constraint :occurred_at_ms, "jidoka_messages_occurred_at_nonnegative",
        check: "occurred_at_ms >= 0"
    end
  end

  sqlite do
    table "jidoka_messages"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 255},
                    session_id: {:varchar, 255},
                    position: :integer,
                    role: {:varchar, 255},
                    request_id: {:varchar, 255},
                    run_id: {:varchar, 255},
                    status: {:varchar, 255},
                    occurred_at_ms: :bigint

    migration_defaults inserted_at: "nil"
    identity_index_names session_position: "jidoka_messages_session_position_index"

    custom_indexes do
      index [:session_id, :request_id], name: "jidoka_messages_session_request_index"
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
        :session_id,
        :position,
        :role,
        :payload,
        :refs,
        :request_id,
        :run_id,
        :status,
        :occurred_at_ms
      ]
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil? false
      primary_key? true
      constraints max_length: 255
    end

    attribute :session_id, :string do
      allow_nil? false
      constraints max_length: 255
    end

    attribute :position, :integer do
      allow_nil? false
      constraints min: 0
    end

    attribute :role, :atom do
      allow_nil? false
      constraints one_of: [:system, :user, :assistant, :tool]
    end

    attribute :payload, :map, allow_nil?: false
    attribute :refs, :map, allow_nil?: false, default: %{}

    attribute :request_id, :string do
      allow_nil? false
      constraints max_length: 255
    end

    attribute :run_id, :string do
      allow_nil? false
      constraints max_length: 255
    end

    attribute :status, :atom do
      allow_nil? false
      constraints one_of: [:completed, :blocked, :failed]
    end

    attribute :occurred_at_ms, :integer do
      allow_nil? false
      constraints min: 0
    end

    create_timestamp :inserted_at
  end

  identities do
    identity :session_position, [:session_id, :position]
  end
end
