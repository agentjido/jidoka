defmodule Jidoka.Repo.Postgres.Migrations.AddChatReplyWork do
  use Ecto.Migration

  def up do
    create table(:jidoka_chat_reply_work, primary_key: false) do
      add :id, :string, primary_key: true, null: false

      add :room_id, references(:jidoka_chat_rooms, type: :string, on_delete: :delete_all),
        null: false

      add :agent_id, :string, null: false

      add :trigger_id, references(:jidoka_chat_messages, type: :string, on_delete: :delete_all),
        null: false

      add :scope, :text, null: false
      add :sequence, :bigint, null: false
      add :status, :text, null: false
      add :retry_after, :bigint, null: false
      add :session_id, :string
      add :context, :map
      add :failure, :text
    end

    create index(:jidoka_chat_reply_work, [:status, :retry_after, :sequence],
             name: :jidoka_chat_reply_work_ready_index
           )

    create index(:jidoka_chat_reply_work, [:room_id, :agent_id, :scope, :sequence],
             name: :jidoka_chat_reply_work_scope_index
           )
  end

  def down do
    drop table(:jidoka_chat_reply_work)
  end
end
