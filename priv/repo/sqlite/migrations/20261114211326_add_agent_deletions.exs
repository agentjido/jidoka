defmodule Jidoka.Repo.Sqlite.Migrations.AddAgentDeletions do
  use Ecto.Migration

  def change do
    create table(:jidoka_agent_deletions, primary_key: false) do
      add :agent_id, :varchar, null: false, size: 64, primary_key: true

      add :state, :varchar,
        null: false,
        default: "blocking",
        size: 255,
        check: %{
          name: "jidoka_agent_deletions_state",
          expr: "state IN ('blocking', 'inactive', 'runtime_deleted', 'completed')"
        }

      add :definition_fingerprint, :varchar, null: false, size: 64

      add :last_stream_version, :integer,
        null: false,
        check: %{name: "jidoka_agent_deletions_stream_version_positive", expr: "last_stream_version > 0"}

      add :last_definition_version, :integer,
        null: false,
        check: %{
          name: "jidoka_agent_deletions_definition_version_positive",
          expr: "last_definition_version > 0"
        }

      add :runtime_deleted_at, :utc_datetime_usec
      add :deleted_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    execute(
      """
      CREATE TRIGGER jidoka_agent_deletions_timestamps_insert
      BEFORE INSERT ON jidoka_agent_deletions
      FOR EACH ROW
      WHEN NOT (
        (NEW.state IN ('blocking', 'inactive') AND NEW.runtime_deleted_at IS NULL AND NEW.deleted_at IS NULL) OR
        (NEW.state = 'runtime_deleted' AND NEW.runtime_deleted_at IS NOT NULL AND NEW.deleted_at IS NULL) OR
        (NEW.state = 'completed' AND NEW.runtime_deleted_at IS NOT NULL AND NEW.deleted_at IS NOT NULL)
      )
      BEGIN
        SELECT RAISE(ABORT, 'jidoka_agent_deletions_timestamps');
      END;
      """,
      "DROP TRIGGER IF EXISTS jidoka_agent_deletions_timestamps_insert"
    )

    execute(
      """
      CREATE TRIGGER jidoka_agent_deletions_timestamps_update
      BEFORE UPDATE OF state, runtime_deleted_at, deleted_at ON jidoka_agent_deletions
      FOR EACH ROW
      WHEN NOT (
        (NEW.state IN ('blocking', 'inactive') AND NEW.runtime_deleted_at IS NULL AND NEW.deleted_at IS NULL) OR
        (NEW.state = 'runtime_deleted' AND NEW.runtime_deleted_at IS NOT NULL AND NEW.deleted_at IS NULL) OR
        (NEW.state = 'completed' AND NEW.runtime_deleted_at IS NOT NULL AND NEW.deleted_at IS NOT NULL)
      )
      BEGIN
        SELECT RAISE(ABORT, 'jidoka_agent_deletions_timestamps');
      END;
      """,
      "DROP TRIGGER IF EXISTS jidoka_agent_deletions_timestamps_update"
    )
  end
end
