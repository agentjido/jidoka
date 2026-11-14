defmodule Jidoka.Repo.Postgres.Migrations.AddSessionRequests do
  use Ecto.Migration

  def change do
    create table(:jidoka_session_requests, primary_key: false) do
      add :id, :varchar, primary_key: true, null: false, size: 36

      add :session_id,
          references(:jidoka_sessions,
            column: :id,
            name: "jidoka_session_requests_session_id_fkey",
            type: :varchar,
            on_delete: :delete_all
          ),
          null: false,
          size: 255

      add :agent_id, :varchar, null: false, size: 64
      add :idempotency_key, :varchar, null: false, size: 255
      add :input, :text, null: false
      add :stream, :boolean, null: false, default: false
      add :input_visibility, :varchar, null: false, default: "visible", size: 255
      add :caller_context, :map, null: false
      add :state, :varchar, null: false, default: "pending", size: 255
      add :operation_id, :varchar, size: 36
      add :response, :map
      add :failure_code, :varchar, size: 255
      add :failure_details, :map, null: false
      add :published_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:jidoka_session_requests, "jidoka_session_requests_state",
             check: "state IN ('pending', 'published', 'failed')"
           )

    create constraint(:jidoka_session_requests, "jidoka_session_requests_visibility",
             check: "input_visibility IN ('visible', 'internal')"
           )

    create unique_index(:jidoka_session_requests, [:session_id, :idempotency_key],
             name: "jidoka_session_requests_idempotency_index"
           )

    create unique_index(:jidoka_session_requests, [:operation_id],
             name: "jidoka_session_requests_operation_index",
             where: "operation_id IS NOT NULL"
           )

    create index(:jidoka_session_requests, [:state, :inserted_at],
             name: "jidoka_session_requests_recovery_index"
           )
  end
end
