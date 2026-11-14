defmodule Jidoka.Repo.Postgres.Migrations.AddSessionRequestHandoff do
  use Ecto.Migration

  def change do
    alter table(:jidoka_session_requests) do
      add :handoff, :varchar, null: false, default: "session", size: 255
    end

    create constraint(:jidoka_session_requests, "jidoka_session_requests_handoff",
             check: "handoff IN ('session', 'chat')"
           )
  end
end
