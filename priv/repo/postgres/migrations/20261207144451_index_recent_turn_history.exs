defmodule Jidoka.Repo.Postgres.Migrations.IndexRecentTurnHistory do
  use Ecto.Migration

  def up do
    create index(:jidoka_history_entries, [:room_id, :agent_id, "at DESC", :entry_id],
             name: :jidoka_history_entries_agent_recent_index
           )

    drop index(:jidoka_history_entries, [:room_id, :agent_id])

    create index(:jidoka_history_entries, [:room_id, "at DESC", :entry_id],
             name: :jidoka_history_entries_room_recent_index
           )
  end

  def down do
    drop index(:jidoka_history_entries, [:room_id, "at DESC", :entry_id],
           name: :jidoka_history_entries_room_recent_index
         )

    create index(:jidoka_history_entries, [:room_id, :agent_id])

    drop index(:jidoka_history_entries, [:room_id, :agent_id, "at DESC", :entry_id],
           name: :jidoka_history_entries_agent_recent_index
         )
  end
end
