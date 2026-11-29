defmodule Jidoka.Repo.Postgres.Migrations.AddChatTurnEventPayload do
  use Ecto.Migration

  def change do
    alter table(:jidoka_chat_turn_events) do
      add :payload, :binary
    end
  end
end
