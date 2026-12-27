defmodule Jidoka.Repo.Postgres.Migrations.CreateAgentDrafts do
  use Ecto.Migration

  def up do
    create table(:jidoka_agent_drafts, primary_key: false) do
      add :id, :text, primary_key: true, null: false
      add :owner_id, :text, null: false
      add :room_id, :text, null: false
      add :version, :integer, null: false
      add :document, :map, null: false
      add :approved, :boolean, null: false
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create index(:jidoka_agent_drafts, [:owner_id, :room_id, :inserted_at])
  end

  def down do
    drop table(:jidoka_agent_drafts)
  end
end
