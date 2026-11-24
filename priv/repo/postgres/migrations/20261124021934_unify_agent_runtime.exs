defmodule Jidoka.Repo.Postgres.Migrations.UnifyAgentRuntime do
  use Ecto.Migration

  def change do
    alter table(:jidoka_ingress_inboxes) do
      add :definition_version, :integer
      add :target_version, :integer
      add :checkpoint_ready, :boolean, null: false, default: false
      add :next_sequence, :bigint, null: false, default: 1
    end

    alter table(:jidoka_ingress_items) do
      add :definition_version, :integer
      add :sequence, :bigint
      add :session_id, :string
      add :delivery, :map
      add :ack_pending, :boolean, null: false, default: false
    end

    create unique_index(:jidoka_ingress_items, [:agent_id, :sequence])
    create index(:jidoka_ingress_items, [:session_id, :state])

    alter table(:jidoka_sessions) do
      add :document, :map
      add :revision, :integer
    end
  end
end
