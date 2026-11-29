defmodule Jidoka.Repo.Postgres.Migrations.CreateChatTurnEvents do
  use Ecto.Migration

  def change do
    create table(:jidoka_chat_turn_events) do
      add :turn_id, references(:jidoka_chat_reply_work, type: :string, on_delete: :delete_all),
        null: false

      add :at, :bigint, null: false
      add :stage, :string, null: false
      add :details, :map, null: false
    end

    create index(:jidoka_chat_turn_events, [:turn_id, :id])
  end
end
