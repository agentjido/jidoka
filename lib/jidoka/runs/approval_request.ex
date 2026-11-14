defmodule Jidoka.Runs.ApprovalRequest do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Runs.Domain

  postgres do
    table "jidoka_run_approvals"
    repo Jidoka.Repo.Postgres

    migration_types run_id: {:varchar, 36},
                    state: {:varchar, 255},
                    decision_key: {:varchar, 255},
                    decision: {:varchar, 255}

    migration_defaults state: ~s("pending"), inserted_at: "nil", updated_at: "nil"

    custom_indexes do
      index [:decision_key],
        unique: true,
        where: "decision_key IS NOT NULL",
        name: "jidoka_run_approvals_decision_key_index"

      index [:state, :inserted_at], name: "jidoka_run_approvals_state_index"
    end

    check_constraints do
      check_constraint :state, "jidoka_run_approvals_state",
        check: "state IN ('pending', 'decided')"

      check_constraint :decision, "jidoka_run_approvals_decision",
        check: "decision IS NULL OR decision IN ('approved', 'denied')"

      check_constraint :state, "jidoka_run_approvals_decision_state",
        check:
          "(state = 'pending' AND decision_key IS NULL AND decision IS NULL AND decision_data IS NULL AND decided_at IS NULL AND signalled_at IS NULL) OR (state = 'decided' AND decision_key IS NOT NULL AND decision IS NOT NULL AND decision_data IS NOT NULL AND decided_at IS NOT NULL)"
    end

    references do
      reference :run, on_delete: :delete
    end
  end

  sqlite do
    table "jidoka_run_approvals"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types run_id: {:varchar, 36},
                    state: {:varchar, 255},
                    decision_key: {:varchar, 255},
                    decision: {:varchar, 255}

    migration_defaults state: ~s("pending"), inserted_at: "nil", updated_at: "nil"

    custom_indexes do
      index [:decision_key],
        unique: true,
        where: "decision_key IS NOT NULL",
        name: "jidoka_run_approvals_decision_key_index"

      index [:state, :inserted_at], name: "jidoka_run_approvals_state_index"
    end

    references do
      reference :run, on_delete: :delete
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
      accept [:run_id, :prompt, :details, :state]
    end

    update :update do
      primary? true
      public? false

      accept [
        :state,
        :decision_key,
        :decision,
        :decision_data,
        :decided_at,
        :signalled_at
      ]
    end
  end

  attributes do
    attribute :run_id, :string do
      allow_nil? false
      primary_key? true
      constraints min_length: 36, max_length: 36
    end

    attribute :prompt, :string do
      allow_nil? false
      constraints min_length: 1, max_length: 2_000
    end

    attribute :details, :map, allow_nil?: false

    attribute :state, :atom do
      allow_nil? false
      default :pending
      constraints one_of: [:pending, :decided]
    end

    attribute :decision_key, :string do
      allow_nil? true
      constraints min_length: 1, max_length: 255
    end

    attribute :decision, :atom do
      allow_nil? true
      constraints one_of: [:approved, :denied]
    end

    attribute :decision_data, :map
    attribute :decided_at, :utc_datetime_usec
    attribute :signalled_at, :utc_datetime_usec
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :run, Jidoka.Runs.BackgroundRun do
      source_attribute :run_id
      destination_attribute :id
      define_attribute? false
      allow_nil? false
    end
  end
end
