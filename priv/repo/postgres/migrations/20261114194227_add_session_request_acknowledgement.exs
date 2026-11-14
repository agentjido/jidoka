defmodule Jidoka.Repo.Postgres.Migrations.AddSessionRequestAcknowledgement do
  use Ecto.Migration

  def change do
    alter table(:jidoka_session_requests) do
      add :acknowledged_at, :utc_datetime_usec
    end
  end
end
