defmodule Jidoka.Repo.Postgres.Migrations.CreateChatTurnEvents do
  use Ecto.Migration

  def up do
    create table(:jidoka_chat_turn_events, primary_key: false) do
      add :id, :bigserial, primary_key: true

      add :turn_id, references(:jidoka_chat_reply_work, type: :string, on_delete: :delete_all),
        null: false

      add :at, :bigint, null: false
      add :stage, :string, null: false
      add :details, :map, null: false
    end

    create index(:jidoka_chat_turn_events, [:turn_id, :id])
  end

  def down do
    drop table(:jidoka_chat_turn_events)
  end
end
