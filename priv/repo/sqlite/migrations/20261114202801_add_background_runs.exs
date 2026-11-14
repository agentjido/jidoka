defmodule Jidoka.Repo.Sqlite.Migrations.AddBackgroundRuns do
  use Ecto.Migration

  def change do
    create table(:jidoka_background_runs, primary_key: false) do
      add :id, :varchar, null: false, size: 36, primary_key: true
      add :agent_id, :varchar, null: false, size: 64
      add :idempotency_key, :varchar, null: false, size: 255

      add :workflow_kind, :varchar,
        null: false,
        size: 255,
        check: %{
          name: "jidoka_background_runs_workflow_kind",
          expr: "workflow_kind IN ('agent_readiness')"
        }

      add :input, :map, null: false

      add :state, :varchar,
        null: false,
        default: "pending",
        size: 255,
        check: %{
          name: "jidoka_background_runs_state",
          expr:
            "state IN ('pending', 'running', 'waiting', 'completed', 'failed', 'uncertain')"
        }

      add :jido_run_id, :varchar, null: false, size: 255
      add :next_wake_at_ms, :bigint
      add :outcome, :map
      add :failure, :map
      add :published_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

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
