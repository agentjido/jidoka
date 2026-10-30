defmodule Jidoka.Repo.Sqlite.Migrations.CreateJidokaSessionsAndMessages do
  use Ecto.Migration

  def up do
    create table(:jidoka_sessions, primary_key: false) do
      add :id, :varchar, size: 255, null: false, primary_key: true
      add :agent_id, :varchar, size: 255, null: false
      add :title, :text, null: false, default: "New conversation"

      add :status, :varchar,
        size: 255,
        null: false,
        default: "open",
        check: %{name: "jidoka_sessions_status", expr: "status IN ('open', 'closed')"}

      add :metadata, :map, null: false, default: %{}

      add :last_message_at_ms, :bigint,
        null: false,
        default: 0,
        check: %{
          name: "jidoka_sessions_last_message_at_nonnegative",
          expr: "last_message_at_ms >= 0"
        }

      timestamps(type: :utc_datetime_usec)
    end

    create index(:jidoka_sessions, [:agent_id, :updated_at],
             name: :jidoka_sessions_agent_activity_index
           )

    create table(:jidoka_messages, primary_key: false) do
      add :id, :varchar, size: 255, null: false, primary_key: true

      add :session_id,
          references(:jidoka_sessions, type: :varchar, on_delete: :delete_all),
          null: false

      add :position, :integer,
        null: false,
        check: %{name: "jidoka_messages_position_nonnegative", expr: "position >= 0"}

      add :role, :varchar,
        size: 255,
        null: false,
        check: %{
          name: "jidoka_messages_role",
          expr: "role IN ('system', 'user', 'assistant', 'tool')"
        }

      add :payload, :map, null: false
      add :refs, :map, null: false, default: %{}
      add :request_id, :varchar, size: 255, null: false
      add :run_id, :varchar, size: 255, null: false

      add :status, :varchar,
        size: 255,
        null: false,
        check: %{
          name: "jidoka_messages_status",
          expr: "status IN ('completed', 'blocked', 'failed')"
        }

      add :occurred_at_ms, :bigint,
        null: false,
        check: %{
          name: "jidoka_messages_occurred_at_nonnegative",
          expr: "occurred_at_ms >= 0"
        }

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:jidoka_messages, [:session_id, :position],
             name: :jidoka_messages_session_position_index
           )

    create index(:jidoka_messages, [:session_id, :request_id],
             name: :jidoka_messages_session_request_index
           )
  end

  def down do
    drop table(:jidoka_messages)
    drop table(:jidoka_sessions)
  end
end
