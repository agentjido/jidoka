defmodule Jidoka.Repo.Postgres.Migrations.CreateJidokaSessionsAndMessages do
  use Ecto.Migration

  def up do
    create table(:jidoka_sessions, primary_key: false) do
      add :id, :string, primary_key: true
      add :actor_id, :string, null: false
      add :title, :text, null: false, default: "New conversation"
      add :status, :string, null: false, default: "open"
      add :metadata, :map, null: false, default: %{}
      add :last_message_at_ms, :bigint, null: false, default: 0

      timestamps(type: :utc_datetime_usec)
    end

    create index(:jidoka_sessions, [:actor_id, :updated_at],
             name: :jidoka_sessions_actor_activity_index
           )

    create constraint(:jidoka_sessions, :jidoka_sessions_status,
             check: "status IN ('open', 'closed')"
           )

    create constraint(:jidoka_sessions, :jidoka_sessions_last_message_at_nonnegative,
             check: "last_message_at_ms >= 0"
           )

    create table(:jidoka_messages, primary_key: false) do
      add :id, :string, primary_key: true

      add :session_id,
          references(:jidoka_sessions, type: :string, on_delete: :delete_all),
          null: false

      add :position, :integer, null: false
      add :role, :string, null: false
      add :payload, :map, null: false
      add :refs, :map, null: false, default: %{}
      add :request_id, :string, null: false
      add :run_id, :string, null: false
      add :status, :string, null: false
      add :occurred_at_ms, :bigint, null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:jidoka_messages, [:session_id, :position],
             name: :jidoka_messages_session_position_index
           )

    create index(:jidoka_messages, [:session_id, :request_id],
             name: :jidoka_messages_session_request_index
           )

    create constraint(:jidoka_messages, :jidoka_messages_position_nonnegative,
             check: "position >= 0"
           )

    create constraint(:jidoka_messages, :jidoka_messages_role,
             check: "role IN ('system', 'user', 'assistant', 'tool')"
           )

    create constraint(:jidoka_messages, :jidoka_messages_status,
             check: "status IN ('completed', 'blocked', 'failed')"
           )

    create constraint(:jidoka_messages, :jidoka_messages_occurred_at_nonnegative,
             check: "occurred_at_ms >= 0"
           )
  end

  def down do
    drop table(:jidoka_messages)
    drop table(:jidoka_sessions)
  end
end
