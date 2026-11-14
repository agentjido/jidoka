defmodule Jidoka.Runs.BackgroundRun do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Runs.Domain

  @states [:pending, :running, :waiting, :completed, :failed, :uncertain]
  @workflow_kinds [:agent_readiness, :agent_approval, :timer_delivery]

  postgres do
    table "jidoka_background_runs"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 36},
                    agent_id: {:varchar, 64},
                    idempotency_key: {:varchar, 255},
                    workflow_kind: {:varchar, 255},
                    state: {:varchar, 255},
                    jido_run_id: {:varchar, 255}

    migration_defaults state: ~s("pending"), inserted_at: "nil", updated_at: "nil"

    custom_indexes do
      index [:agent_id, :idempotency_key],
        unique: true,
        name: "jidoka_background_runs_agent_idempotency_index"

      index [:jido_run_id],
        unique: true,
        name: "jidoka_background_runs_jido_run_id_index"

      index [:state, :inserted_at], name: "jidoka_background_runs_recovery_index"
    end

    check_constraints do
      check_constraint :workflow_kind, "jidoka_background_runs_workflow_kind",
        check: "workflow_kind IN ('agent_readiness', 'agent_approval', 'timer_delivery')"

      check_constraint :state, "jidoka_background_runs_state",
        check: "state IN ('pending', 'running', 'waiting', 'completed', 'failed', 'uncertain')"
    end
  end

  sqlite do
    table "jidoka_background_runs"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 36},
                    agent_id: {:varchar, 64},
                    idempotency_key: {:varchar, 255},
                    workflow_kind: {:varchar, 255},
                    state: {:varchar, 255},
                    jido_run_id: {:varchar, 255}

    migration_defaults state: ~s("pending"), inserted_at: "nil", updated_at: "nil"

    custom_indexes do
      index [:agent_id, :idempotency_key],
        unique: true,
        name: "jidoka_background_runs_agent_idempotency_index"

      index [:jido_run_id],
        unique: true,
        name: "jidoka_background_runs_jido_run_id_index"

      index [:state, :inserted_at], name: "jidoka_background_runs_recovery_index"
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
        :idempotency_key,
        :workflow_kind,
        :input,
        :state,
        :jido_run_id
      ]
    end

    update :update do
      primary? true
      public? false

      accept [
        :state,
        :next_wake_at_ms,
        :outcome,
        :failure,
        :published_at
      ]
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
      constraints min_length: 36, max_length: 36
    end

    attribute :agent_id, :string do
      allow_nil? false
      constraints max_length: 64, match: ~r/^[a-z][a-z0-9_-]*$/
    end

    attribute :idempotency_key, :string do
      allow_nil? false
      constraints min_length: 1, max_length: 255
    end

    attribute :workflow_kind, :atom do
      allow_nil? false
      constraints one_of: @workflow_kinds
    end

    attribute :input, :map, allow_nil?: false

    attribute :state, :atom do
      allow_nil? false
      default :pending
      constraints one_of: @states
    end

    attribute :jido_run_id, :string do
      allow_nil? false
      constraints min_length: 1, max_length: 255
    end

    attribute :next_wake_at_ms, :integer do
      allow_nil? true
      constraints min: 0
    end

    attribute :outcome, :map
    attribute :failure, :map
    attribute :published_at, :utc_datetime_usec
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end
end
