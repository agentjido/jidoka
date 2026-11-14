defmodule Jidoka.Repo.Postgres.Migrations.AddAgentOperations do
  use Ecto.Migration

  def change do
    create table(:jidoka_agent_operations, primary_key: false) do
      add :id, :varchar, null: false, size: 36, primary_key: true
      add :agent_id, :varchar, null: false, size: 64
      add :idempotency_key, :varchar, null: false, size: 255
      add :signal, :map, null: false
      add :state, :varchar, null: false, default: "pending", size: 255
      add :result_status, :varchar, null: true, size: 255
      add :result, :map, null: true
      add :completed_at_ms, :bigint, null: true
      add :acknowledged_at, :utc_datetime_usec, null: true
      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:jidoka_agent_operations, :jidoka_agent_operations_state,
             check: "state IN ('pending', 'submitted', 'terminal', 'acknowledged')"
           )

    create constraint(:jidoka_agent_operations, :jidoka_agent_operations_result_status,
             check:
               "result_status IS NULL OR result_status IN ('committed', 'failed', 'cancelled', 'timed_out')"
           )

    create unique_index(:jidoka_agent_operations, [:agent_id, :idempotency_key],
             name: :jidoka_agent_operations_agent_idempotency_index
           )

    create index(:jidoka_agent_operations, [:agent_id, :state],
             name: :jidoka_agent_operations_agent_state_index
           )
  end
end
