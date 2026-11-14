defmodule Jidoka.Repo.Postgres.Migrations.AddRunApprovals do
  use Ecto.Migration

  def up do
    drop constraint(:jidoka_background_runs, :jidoka_background_runs_workflow_kind)

    create constraint(:jidoka_background_runs, :jidoka_background_runs_workflow_kind,
             check: "workflow_kind IN ('agent_readiness', 'agent_approval')"
           )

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
      add :state, :varchar, null: false, default: "pending", size: 255
      add :decision_key, :varchar, size: 255
      add :decision, :varchar, size: 255
      add :decision_data, :map
      add :decided_at, :utc_datetime_usec
      add :signalled_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:jidoka_run_approvals, :jidoka_run_approvals_state,
             check: "state IN ('pending', 'decided')"
           )

    create constraint(:jidoka_run_approvals, :jidoka_run_approvals_decision,
             check: "decision IS NULL OR decision IN ('approved', 'denied')"
           )

    create constraint(:jidoka_run_approvals, :jidoka_run_approvals_decision_state,
             check:
               "(state = 'pending' AND decision_key IS NULL AND decision IS NULL AND decision_data IS NULL AND decided_at IS NULL AND signalled_at IS NULL) OR (state = 'decided' AND decision_key IS NOT NULL AND decision IS NOT NULL AND decision_data IS NOT NULL AND decided_at IS NOT NULL)"
           )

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

    drop constraint(:jidoka_background_runs, :jidoka_background_runs_workflow_kind)

    create constraint(:jidoka_background_runs, :jidoka_background_runs_workflow_kind,
             check: "workflow_kind IN ('agent_readiness')"
           )
  end
end
