defmodule Jidoka.Repo.Sqlite.Migrations.CreateAgentDefinitionRevisions do
  use Ecto.Migration
  import Jidoka.Repo.Sqlite, only: [add_checked: 3]

  def change do
    create table(:jidoka_agent_revision, primary_key: false) do
      add :agent_id, :string, size: 64, primary_key: true, null: false

      add_checked(:version, :integer,
        primary_key: true,
        null: false,
        check: %{name: "jidoka_agent_revision_version_positive", expr: "version > 0"}
      )

      add :document, :map, null: false

      add_checked(:restored_from, :integer,
        check: %{
          name: "jidoka_agent_revision_restore_source",
          expr: "restored_from > 0 AND restored_from < version"
        }
      )

      add :inserted_at, :utc_datetime_usec, null: false
    end
  end
end
