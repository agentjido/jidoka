defmodule Jidoka.Repo.Postgres.Migrations.AddChatTurnEventPayload do
  use Ecto.Migration

  def up do
    alter table(:jidoka_chat_turn_events) do
      add :payload, :binary
    end
  end

  def down do
    alter table(:jidoka_chat_turn_events) do
      remove :payload
    end
  end
end
