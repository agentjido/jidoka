defmodule Jidoka.Repo.Sqlite.Migrations.AddRunApprovals do
  use Ecto.Migration

  def up do
    rebuild_background_runs("workflow_kind IN ('agent_readiness', 'agent_approval')")

    create table(:jidoka_run_approvals, primary_key: false) do
      add :run_id,
          references(:jidoka_background_runs,
            column: :id,
            name: "jidoka_run_approvals_run_id_fkey",
            type: :varchar,
            on_delete: :delete_all
          ),
          primary_key: true,
          null: false,
          size: 36

      add :prompt, :text, null: false
      add :details, :map, null: false

      add :state, :varchar,
        null: false,
        default: "pending",
        size: 255,
        check: %{
          name: "jidoka_run_approvals_state",
          expr: "state IN ('pending', 'decided')"
        }

      add :decision_key, :varchar,
        size: 255,
        check: %{
          name: "jidoka_run_approvals_decision_state",
          expr:
            "(state = 'pending' AND decision_key IS NULL AND decision IS NULL AND decision_data IS NULL AND decided_at IS NULL AND signalled_at IS NULL) OR (state = 'decided' AND decision_key IS NOT NULL AND decision IS NOT NULL AND decision_data IS NOT NULL AND decided_at IS NOT NULL)"
        }

      add :decision, :varchar,
        size: 255,
        check: %{
          name: "jidoka_run_approvals_decision",
          expr: "decision IS NULL OR decision IN ('approved', 'denied')"
        }

      add :decision_data, :map
      add :decided_at, :utc_datetime_usec
      add :signalled_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false
      add :updated_at, :utc_datetime_usec, null: false
    end

    create unique_index(:jidoka_run_approvals, [:decision_key],
             name: :jidoka_run_approvals_decision_key_index,
             where: "decision_key IS NOT NULL"
           )

    create index(:jidoka_run_approvals, [:state, :inserted_at],
             name: :jidoka_run_approvals_state_index
           )
  end

  def down do
    drop table(:jidoka_run_approvals)
    rebuild_background_runs("workflow_kind IN ('agent_readiness')")
  end

  defp rebuild_background_runs(workflow_check) do
    execute("""
    CREATE TABLE jidoka_background_runs_next (
      id VARCHAR PRIMARY KEY NOT NULL,
      agent_id VARCHAR NOT NULL,
      idempotency_key VARCHAR NOT NULL,
      workflow_kind VARCHAR NOT NULL CONSTRAINT jidoka_background_runs_workflow_kind CHECK (#{workflow_check}),
      input TEXT NOT NULL,
      state VARCHAR DEFAULT 'pending' NOT NULL CONSTRAINT jidoka_background_runs_state CHECK (state IN ('pending', 'running', 'waiting', 'completed', 'failed', 'uncertain')),
      jido_run_id VARCHAR NOT NULL,
      next_wake_at_ms INTEGER,
      outcome TEXT,
      failure TEXT,
      published_at TEXT,
      inserted_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    """)

    execute("""
    INSERT INTO jidoka_background_runs_next (
      id, agent_id, idempotency_key, workflow_kind, input, state, jido_run_id,
      next_wake_at_ms, outcome, failure, published_at, inserted_at, updated_at
    )
    SELECT
      id, agent_id, idempotency_key, workflow_kind, input, state, jido_run_id,
      next_wake_at_ms, outcome, failure, published_at, inserted_at, updated_at
    FROM jidoka_background_runs
    """)

    execute("DROP TABLE jidoka_background_runs")
    execute("ALTER TABLE jidoka_background_runs_next RENAME TO jidoka_background_runs")

    create unique_index(:jidoka_background_runs, [:agent_id, :idempotency_key],
             name: :jidoka_background_runs_agent_idempotency_index
           )

    create unique_index(:jidoka_background_runs, [:jido_run_id],
             name: :jidoka_background_runs_jido_run_id_index
           )

    create index(:jidoka_background_runs, [:state, :inserted_at],
             name: :jidoka_background_runs_recovery_index
           )

  end
end
