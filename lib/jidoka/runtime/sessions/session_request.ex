defmodule Jidoka.Runtime.Sessions.SessionRequest do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Runtime.Sessions.Domain

  @states [:pending, :published, :failed]
  @handoffs [:session, :chat]

  postgres do
    table "jidoka_session_requests"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 36},
                    session_id: {:varchar, 255},
                    agent_id: {:varchar, 64},
                    idempotency_key: {:varchar, 255},
                    input: :text,
                    input_visibility: {:varchar, 255},
                    handoff: {:varchar, 255},
                    state: {:varchar, 255},
                    operation_id: {:varchar, 36},
                    failure_code: {:varchar, 255}

    migration_defaults stream: "false",
                       input_visibility: ~s("visible"),
                       handoff: ~s("session"),
                       state: ~s("pending"),
                       inserted_at: "nil",
                       updated_at: "nil"

    custom_indexes do
      index [:session_id, :idempotency_key],
        unique: true,
        name: "jidoka_session_requests_idempotency_index"

      index [:operation_id],
        unique: true,
        where: "operation_id IS NOT NULL",
        name: "jidoka_session_requests_operation_index"

      index [:state, :inserted_at], name: "jidoka_session_requests_recovery_index"
    end

    check_constraints do
      check_constraint :state, "jidoka_session_requests_state",
        check: "state IN ('pending', 'published', 'failed')"

      check_constraint :input_visibility, "jidoka_session_requests_visibility",
        check: "input_visibility IN ('visible', 'internal')"

      check_constraint :handoff, "jidoka_session_requests_handoff",
        check: "handoff IN ('session', 'chat')"
    end

    references do
      reference :session, on_delete: :delete
    end
  end

  sqlite do
    table "jidoka_session_requests"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 36},
                    session_id: {:varchar, 255},
                    agent_id: {:varchar, 64},
                    idempotency_key: {:varchar, 255},
                    input: :text,
                    input_visibility: {:varchar, 255},
                    handoff: {:varchar, 255},
                    state: {:varchar, 255},
                    operation_id: {:varchar, 36},
                    failure_code: {:varchar, 255}

    migration_defaults stream: "false",
                       input_visibility: ~s("visible"),
                       handoff: ~s("session"),
                       state: ~s("pending"),
                       inserted_at: "nil",
                       updated_at: "nil"

    custom_indexes do
      index [:session_id, :idempotency_key],
        unique: true,
        name: "jidoka_session_requests_idempotency_index"

      index [:operation_id],
        unique: true,
        where: "operation_id IS NOT NULL",
        name: "jidoka_session_requests_operation_index"

      index [:state, :inserted_at], name: "jidoka_session_requests_recovery_index"
    end

    references do
      reference :session, on_delete: :delete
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
        :agent_id,
        :idempotency_key,
        :input,
        :stream,
        :input_visibility,
        :caller_context,
        :handoff,
        :state
      ]
    end

    update :update do
      primary? true
      public? false
      require_atomic? false

      accept [
        :state,
        :operation_id,
        :response,
        :failure_code,
        :failure_details,
        :published_at,
        :acknowledged_at
      ]
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil? false
      primary_key? true
      constraints min_length: 36, max_length: 36
    end

    attribute :session_id, :string, allow_nil?: false
    attribute :agent_id, :string, allow_nil?: false

    attribute :idempotency_key, :string do
      allow_nil? false
      constraints min_length: 1, max_length: 255
    end

    attribute :input, :string, allow_nil?: false
    attribute :stream, :boolean, allow_nil?: false, default: false

    attribute :input_visibility, :atom do
      allow_nil? false
      default :visible
      constraints one_of: [:visible, :internal]
    end

    attribute :caller_context, :map, allow_nil?: false, default: %{}

    attribute :handoff, :atom do
      allow_nil? false
      default :session
      constraints one_of: @handoffs
    end

    attribute :state, :atom do
      allow_nil? false
      default :pending
      constraints one_of: @states
    end

    attribute :operation_id, :string
    attribute :response, :map
    attribute :failure_code, :string
    attribute :failure_details, :map, allow_nil?: false, default: %{}
    attribute :published_at, :utc_datetime_usec
    attribute :acknowledged_at, :utc_datetime_usec
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  identities do
    identity :idempotency, [:session_id, :idempotency_key]
  end

  relationships do
    belongs_to :session, Jidoka.Runtime.Sessions.Session do
      source_attribute :session_id
      destination_attribute :id
      define_attribute? false
      allow_nil? false
    end
  end
end
