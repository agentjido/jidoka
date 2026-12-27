defmodule Jidoka.Repo.Postgres.Migrations.CreateAgentDefinitionRevisions do
  use Ecto.Migration

  def up do
    create table(:jidoka_agent_revision, primary_key: false) do
      add :agent_id, :string, size: 64, primary_key: true, null: false
      add :version, :integer, primary_key: true, null: false
      add :document, :map, null: false
      add :restored_from, :integer
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create constraint(:jidoka_agent_revision, :jidoka_agent_revision_version_positive,
             check: "version > 0"
           )

    create constraint(:jidoka_agent_revision, :jidoka_agent_revision_restore_source,
             check: "restored_from > 0 AND restored_from < version"
           )
  end

  def down do
    drop table(:jidoka_agent_revision)
  end
end
