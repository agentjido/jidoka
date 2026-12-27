defmodule Jidoka.Repo.Postgres.Migrations.CreateRuntimeWork do
  use Ecto.Migration

  def up do
    create table(:jidoka_runtime_work, primary_key: false) do
      add :agent_id, :string, primary_key: true, null: false
      add :definition_id, :string, null: false
      add :definition_version, :bigint, null: false
      add :binding_digest, :string
      add :work_state, :string, null: false
      add :turn_id, :string
      add :waiting, :map, null: false
      add :last_outcome, :string
      add :session_id, :string
    end

    create index(:jidoka_runtime_work, [:definition_id, :definition_version, :agent_id],
             name: :jidoka_runtime_work_definition_index
           )

    create index(:jidoka_runtime_work, [:work_state, :agent_id],
             name: :jidoka_runtime_work_state_index
           )
  end

  def down do
    drop table(:jidoka_runtime_work)
  end
end
