defmodule Jidoka.Agents.AgentOperation do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Agents.Domain

  postgres do
    table "jidoka_agent_operations"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 36},
                    agent_id: {:varchar, 64},
                    idempotency_key: {:varchar, 255},
                    state: {:varchar, 255},
                    result_status: {:varchar, 255}

    migration_defaults state: ~s("pending"), inserted_at: "nil", updated_at: "nil"

    check_constraints do
      check_constraint :state, "jidoka_agent_operations_state",
        check: "state IN ('pending', 'submitted', 'terminal', 'acknowledged')"

      check_constraint :result_status, "jidoka_agent_operations_result_status",
        check:
          "result_status IS NULL OR result_status IN ('committed', 'failed', 'cancelled', 'timed_out')"
    end

    custom_indexes do
      index [:agent_id, :idempotency_key],
        unique: true,
        name: "jidoka_agent_operations_agent_idempotency_index"

      index [:agent_id, :state], name: "jidoka_agent_operations_agent_state_index"
    end
  end

  sqlite do
    table "jidoka_agent_operations"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 36},
                    agent_id: {:varchar, 64},
                    idempotency_key: {:varchar, 255},
                    state: {:varchar, 255},
                    result_status: {:varchar, 255}

    migration_defaults state: ~s("pending"), inserted_at: "nil", updated_at: "nil"

    custom_indexes do
      index [:agent_id, :idempotency_key],
        unique: true,
        name: "jidoka_agent_operations_agent_idempotency_index"

      index [:agent_id, :state], name: "jidoka_agent_operations_agent_state_index"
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

      accept [:id, :agent_id, :idempotency_key, :signal, :state]
    end

    update :update do
      primary? true
      public? false
      require_atomic? false

      accept [:state, :result_status, :result, :completed_at_ms, :acknowledged_at]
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
      constraints max_length: 36, min_length: 36
    end

    attribute :agent_id, :string do
      allow_nil? false
      constraints max_length: 64, match: ~r/^[a-z][a-z0-9_-]*$/
    end

    attribute :idempotency_key, :string do
      allow_nil? false
      constraints max_length: 255, min_length: 1
    end

    attribute :signal, :map do
      allow_nil? false
    end

    attribute :state, :atom do
      allow_nil? false
      default :pending
      constraints one_of: [:pending, :submitted, :terminal, :acknowledged]
    end

    attribute :result_status, :atom do
      allow_nil? true
      constraints one_of: [:committed, :failed, :cancelled, :timed_out]
    end

    attribute :result, :map do
      allow_nil? true
    end

    attribute :completed_at_ms, :integer do
      allow_nil? true
      constraints min: 0
    end

    attribute :acknowledged_at, :utc_datetime_usec do
      allow_nil? true
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end
end
