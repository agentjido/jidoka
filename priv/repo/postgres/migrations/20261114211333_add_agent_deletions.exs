defmodule Jidoka.Repo.Postgres.Migrations.AddAgentDeletions do
  use Ecto.Migration

  def change do
    create table(:jidoka_agent_deletions, primary_key: false) do
      add :agent_id, :varchar, null: false, size: 64, primary_key: true
      add :state, :varchar, null: false, default: "blocking", size: 255
      add :definition_fingerprint, :varchar, null: false, size: 64
      add :last_stream_version, :integer, null: false
      add :last_definition_version, :integer, null: false
      add :runtime_deleted_at, :utc_datetime_usec
      add :deleted_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:jidoka_agent_deletions, :jidoka_agent_deletions_state,
             check: "state IN ('blocking', 'inactive', 'runtime_deleted', 'completed')"
           )

    create constraint(
             :jidoka_agent_deletions,
             :jidoka_agent_deletions_stream_version_positive,
             check: "last_stream_version > 0"
           )

    create constraint(
             :jidoka_agent_deletions,
             :jidoka_agent_deletions_definition_version_positive,
             check: "last_definition_version > 0"
           )

    create constraint(:jidoka_agent_deletions, :jidoka_agent_deletions_timestamps,
             check:
               "(state IN ('blocking', 'inactive') AND runtime_deleted_at IS NULL AND deleted_at IS NULL) OR " <>
                 "(state = 'runtime_deleted' AND runtime_deleted_at IS NOT NULL AND deleted_at IS NULL) OR " <>
                 "(state = 'completed' AND runtime_deleted_at IS NOT NULL AND deleted_at IS NOT NULL)"
           )
  end
end
