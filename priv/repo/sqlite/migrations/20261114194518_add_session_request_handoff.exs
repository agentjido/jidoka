defmodule Jidoka.Repo.Sqlite.Migrations.AddSessionRequestHandoff do
  use Ecto.Migration

  def change do
    alter table(:jidoka_session_requests) do
      add :handoff, :varchar, null: false, default: "session", size: 255
    end
  end
end
