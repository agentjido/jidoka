defmodule Jidoka.Repo.Sqlite.Migrations.AddTurnHistoryQueue do
  use Ecto.Migration

  def change do
    alter table(:jidoka_chat_reply_work) do
      add :history_pending_at, :bigint, default: 0
    end

    create index(:jidoka_chat_reply_work, [:status, :history_pending_at, :id],
             name: :jidoka_chat_reply_work_history_index
           )
  end
end
