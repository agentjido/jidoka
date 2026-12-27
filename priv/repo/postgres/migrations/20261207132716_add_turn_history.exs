defmodule Jidoka.Repo.Postgres.Migrations.AddTurnHistory do
  use Ecto.Migration

  def up do
    alter table(:jidoka_chat_reply_work) do
      add :history_pending_at, :bigint, default: 0
    end

    create index(:jidoka_chat_reply_work, [:status, :history_pending_at, :id],
             name: :jidoka_chat_reply_work_history_index
           )

    create table(:jidoka_history_entries, primary_key: false) do
      add :entry_id, :text, null: false
      add :room_id, :text, null: false
      add :agent_id, :text, null: false
      add :session_id, :text, primary_key: true, null: false
      add :turn_id, :text, null: false
      add :sequence, :bigint, primary_key: true, null: false
      add :at, :bigint, null: false
      add :kind, :text, null: false
      add :name, :text
      add :body, :text, null: false
    end

    create unique_index(:jidoka_history_entries, [:entry_id])
    create index(:jidoka_history_entries, [:room_id, :agent_id])
  end

  def down do
    drop table(:jidoka_history_entries)

    alter table(:jidoka_chat_reply_work) do
      remove :history_pending_at
    end
  end
end
