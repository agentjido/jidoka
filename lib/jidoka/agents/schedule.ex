defmodule Jidoka.Agents.Schedule do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Agents.Domain

  @kinds [:cron, :once]
  @misfire_policies [:fire_once, :skip]
  @delivery_statuses [:active, :failed]

  postgres do
    table "jidoka_agent_schedules"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 255},
                    agent_id: {:varchar, 255},
                    kind: {:varchar, 255},
                    job_key: {:varchar, 255},
                    timezone: {:varchar, 255},
                    generation: :integer,
                    misfire_policy: {:varchar, 255},
                    delivery_status: {:varchar, 255},
                    lease_id: {:varchar, 255},
                    lease_owner: {:varchar, 255},
                    attempt_count: :integer,
                    last_occurrence_id: {:varchar, 255},
                    last_failure_code: {:varchar, 255}

    migration_defaults misfire_policy: ~s("fire_once"),
                       delivery_status: ~s("active"),
                       attempt_count: "0",
                       inserted_at: "nil",
                       updated_at: "nil"

    identity_index_names agent_job: "jidoka_agent_schedules_agent_job_index"

    custom_indexes do
      index [:next_occurrence_at, :lease_expires_at],
        name: "jidoka_agent_schedules_due_index"

      index [:lease_id],
        name: "jidoka_agent_schedules_lease_index",
        unique: true,
        where: "lease_id IS NOT NULL"
    end

    check_constraints do
      check_constraint :kind, "jidoka_agent_schedules_kind", check: "kind IN ('cron', 'once')"

      check_constraint :misfire_policy, "jidoka_agent_schedules_misfire_policy",
        check: "misfire_policy IN ('fire_once', 'skip')"

      check_constraint :delivery_status, "jidoka_agent_schedules_delivery_status",
        check: "delivery_status IN ('active', 'failed')"

      check_constraint :attempt_count, "jidoka_agent_schedules_attempt_count_nonnegative",
        check: "attempt_count >= 0"

      check_constraint :delivery_status, "jidoka_agent_schedules_failed_terminal",
        check:
          "delivery_status <> 'failed' OR (next_occurrence_at IS NULL AND last_failure_code IS NOT NULL AND last_failed_at IS NOT NULL)"

      check_constraint [:lease_id, :lease_owner, :lease_expires_at],
                       "jidoka_agent_schedules_lease_state",
                       check:
                         "(lease_id IS NULL AND lease_owner IS NULL AND lease_expires_at IS NULL) OR (lease_id IS NOT NULL AND lease_owner IS NOT NULL AND lease_expires_at IS NOT NULL)"
    end

    references do
      # The Agent table is a rebuildable projection.
      reference :agent, ignore?: true
    end
  end

  sqlite do
    table "jidoka_agent_schedules"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 255},
                    agent_id: {:varchar, 255},
                    kind: {:varchar, 255},
                    job_key: {:varchar, 255},
                    timezone: {:varchar, 255},
                    generation: :integer,
                    misfire_policy: {:varchar, 255},
                    delivery_status: {:varchar, 255},
                    lease_id: {:varchar, 255},
                    lease_owner: {:varchar, 255},
                    attempt_count: :integer,
                    last_occurrence_id: {:varchar, 255},
                    last_failure_code: {:varchar, 255}

    migration_defaults misfire_policy: ~s("fire_once"),
                       delivery_status: ~s("active"),
                       attempt_count: "0",
                       inserted_at: "nil",
                       updated_at: "nil"

    identity_index_names agent_job: "jidoka_agent_schedules_agent_job_index"

    custom_indexes do
      index [:next_occurrence_at, :lease_expires_at],
        name: "jidoka_agent_schedules_due_index"

      index [:lease_id],
        name: "jidoka_agent_schedules_lease_index",
        unique: true,
        where: "lease_id IS NOT NULL"
    end

    custom_statements do
      statement :lease_state_insert do
        up """
        CREATE TRIGGER jidoka_agent_schedules_lease_state_insert
        BEFORE INSERT ON jidoka_agent_schedules
        FOR EACH ROW
        WHEN NOT (
          (NEW.lease_id IS NULL AND NEW.lease_owner IS NULL AND NEW.lease_expires_at IS NULL) OR
          (NEW.lease_id IS NOT NULL AND NEW.lease_owner IS NOT NULL AND NEW.lease_expires_at IS NOT NULL)
        )
        BEGIN
          SELECT RAISE(ABORT, 'jidoka_agent_schedules_lease_state');
        END;
        """

        down "DROP TRIGGER IF EXISTS jidoka_agent_schedules_lease_state_insert;"
      end

      statement :lease_state_update do
        up """
        CREATE TRIGGER jidoka_agent_schedules_lease_state_update
        BEFORE UPDATE OF lease_id, lease_owner, lease_expires_at ON jidoka_agent_schedules
        FOR EACH ROW
        WHEN NOT (
          (NEW.lease_id IS NULL AND NEW.lease_owner IS NULL AND NEW.lease_expires_at IS NULL) OR
          (NEW.lease_id IS NOT NULL AND NEW.lease_owner IS NOT NULL AND NEW.lease_expires_at IS NOT NULL)
        )
        BEGIN
          SELECT RAISE(ABORT, 'jidoka_agent_schedules_lease_state');
        END;
        """

        down "DROP TRIGGER IF EXISTS jidoka_agent_schedules_lease_state_update;"
      end
    end

    references do
      # The Agent table is a rebuildable projection.
      reference :agent, ignore?: true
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
        :kind,
        :job_key,
        :job_data,
        :scope_data,
        :cron_expression,
        :timezone,
        :generation,
        :signal,
        :misfire_policy,
        :delivery_status,
        :next_occurrence_at,
        :lease_id,
        :lease_owner,
        :lease_expires_at,
        :attempt_count,
        :last_occurrence_id,
        :last_scheduled_at,
        :last_delivered_at,
        :last_failure_code,
        :last_failed_at
      ]
    end

    update :update do
      primary? true
      public? false

      accept [
        :kind,
        :job_data,
        :scope_data,
        :cron_expression,
        :timezone,
        :generation,
        :signal,
        :misfire_policy,
        :delivery_status,
        :next_occurrence_at,
        :lease_id,
        :lease_owner,
        :lease_expires_at,
        :attempt_count,
        :last_occurrence_id,
        :last_scheduled_at,
        :last_delivered_at,
        :last_failure_code,
        :last_failed_at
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
      public? true
      constraints max_length: 255
    end

    attribute :agent_id, :string, allow_nil?: false, public?: true, constraints: [max_length: 64]

    attribute :kind, :atom do
      allow_nil? false
      public? true
      constraints one_of: @kinds
    end

    attribute :job_key, :string, allow_nil?: false, public?: true, constraints: [max_length: 255]
    attribute :job_data, :binary, allow_nil?: false
    attribute :scope_data, :binary, allow_nil?: false
    attribute :cron_expression, :string, public?: true
    attribute :timezone, :string, allow_nil?: false, public?: true, default: "Etc/UTC"
    attribute :generation, :integer, public?: true, constraints: [min: 0, max: 2_147_483_647]
    attribute :signal, :map, allow_nil?: false

    attribute :misfire_policy, :atom do
      allow_nil? false
      public? true
      default :fire_once
      constraints one_of: @misfire_policies
    end

    attribute :delivery_status, :atom do
      allow_nil? false
      public? true
      default :active
      constraints one_of: @delivery_statuses
    end

    attribute :next_occurrence_at, :utc_datetime_usec, public?: true
    attribute :lease_id, :string, public?: true
    attribute :lease_owner, :string, public?: true
    attribute :lease_expires_at, :utc_datetime_usec, public?: true

    attribute :attempt_count, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
    end

    attribute :last_occurrence_id, :string, public?: true
    attribute :last_scheduled_at, :utc_datetime_usec, public?: true
    attribute :last_delivered_at, :utc_datetime_usec, public?: true
    attribute :last_failure_code, :string, public?: true, constraints: [max_length: 255]
    attribute :last_failed_at, :utc_datetime_usec, public?: true
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  identities do
    identity :agent_job, [:agent_id, :job_key]
  end

  relationships do
    belongs_to :agent, Jidoka.Agents.Agent do
      source_attribute :agent_id
      destination_attribute :id
      define_attribute? false
      allow_nil? false
    end
  end
end
