defmodule Jidoka.Repo.Postgres.Migrations.AddTimerDeliveryRuns do
  use Ecto.Migration

  def up do
    drop constraint(:jidoka_background_runs, :jidoka_background_runs_workflow_kind)

    create constraint(:jidoka_background_runs, :jidoka_background_runs_workflow_kind,
             check: "workflow_kind IN ('agent_readiness', 'agent_approval', 'timer_delivery')"
           )
  end

  def down do
    drop constraint(:jidoka_background_runs, :jidoka_background_runs_workflow_kind)

    create constraint(:jidoka_background_runs, :jidoka_background_runs_workflow_kind,
             check: "workflow_kind IN ('agent_readiness', 'agent_approval')"
           )
  end
end
