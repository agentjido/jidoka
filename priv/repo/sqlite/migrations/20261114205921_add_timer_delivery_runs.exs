defmodule Jidoka.Repo.Sqlite.Migrations.AddTimerDeliveryRuns do
  use Ecto.Migration

  @disable_ddl_transaction true

  def up do
    execute("PRAGMA foreign_keys = OFF")

    rebuild_background_runs(
      "workflow_kind IN ('agent_readiness', 'agent_approval', 'timer_delivery')"
    )

    execute("PRAGMA foreign_key_check")
    execute("PRAGMA foreign_keys = ON")
  end

  def down do
    execute("PRAGMA foreign_keys = OFF")
    rebuild_background_runs("workflow_kind IN ('agent_readiness', 'agent_approval')")
    execute("PRAGMA foreign_key_check")
    execute("PRAGMA foreign_keys = ON")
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
