defmodule Jidoka.Repo.Postgres.Migrations.AddChatThreadHistory do
  use Ecto.Migration

  def up do
    alter table(:jidoka_chat_messages) do
      add :thread_id, :string
      add :reply_to_id, :string
      add :author_key, :text
      add :reply_author_key, :text
      add :thread_activity_sequence, :bigint
      add :thread_reply_count, :bigint, default: 0, null: false
    end

    flush()

    execute """
    UPDATE jidoka_chat_messages
    SET author_key = (payload -> 'actor' ->> 'kind') || ':' || (payload -> 'actor' ->> 'id')
    """

    execute """
    UPDATE jidoka_chat_messages AS message
    SET reply_to_id = parent.id, reply_author_key = parent.author_key
    FROM jidoka_chat_messages AS parent
    WHERE parent.id = COALESCE(message.payload ->> 'reply_to_id', message.payload ->> 'thread_id')
      AND parent.room_id = message.room_id
      AND parent.sequence < message.sequence
    """

    create index(:jidoka_chat_messages, [:room_id, :reply_to_id],
             name: :jidoka_chat_messages_room_parent_backfill_index
           )

    flush()

    execute """
    WITH RECURSIVE thread_members AS (
      SELECT id, room_id, id AS root_id, sequence
      FROM jidoka_chat_messages
      WHERE reply_to_id IS NULL
        AND (payload ->> 'thread_id' IS NULL OR payload ->> 'thread_id' = id)
      UNION ALL
      SELECT message.id, message.room_id, parent.root_id, message.sequence
      FROM thread_members AS parent
      JOIN jidoka_chat_messages AS message ON message.room_id = parent.room_id
        AND message.sequence > parent.sequence
        AND message.reply_to_id = parent.id
      WHERE message.payload ->> 'thread_id' IS NULL
        OR message.payload ->> 'thread_id' = parent.root_id
    )
    UPDATE jidoka_chat_messages AS message
    SET thread_id = member.root_id
    FROM thread_members AS member
    WHERE member.id = message.id AND member.id <> member.root_id
    """

    execute """
    UPDATE jidoka_chat_messages
    SET reply_to_id = NULL, reply_author_key = NULL
    WHERE thread_id IS NULL AND reply_to_id IS NOT NULL
    """

    drop index(:jidoka_chat_messages, [:room_id, :reply_to_id],
           name: :jidoka_chat_messages_room_parent_backfill_index
         )

    create index(:jidoka_chat_messages, [:room_id, :thread_id, :sequence],
             name: :jidoka_chat_messages_thread_sequence_index
           )

    create index(:jidoka_chat_messages, [:room_id, :author_key, :sequence],
             name: :jidoka_chat_messages_author_sequence_index
           )

    create index(:jidoka_chat_messages, [:room_id, :reply_author_key, :sequence],
             name: :jidoka_chat_messages_reply_author_sequence_index
           )

    execute """
    UPDATE jidoka_chat_messages AS root
    SET thread_activity_sequence = activity.last_sequence, thread_reply_count = activity.reply_count
    FROM (
      SELECT room_id, thread_id, MAX(sequence) AS last_sequence, COUNT(*) AS reply_count
      FROM jidoka_chat_messages
      WHERE thread_id IS NOT NULL
      GROUP BY room_id, thread_id
    ) AS activity
    WHERE root.room_id = activity.room_id AND root.id = activity.thread_id
    """

    create index(:jidoka_chat_messages, [:room_id, :thread_activity_sequence],
             name: :jidoka_chat_messages_threads_activity_index
           )

    create table(:jidoka_chat_message_mentions, primary_key: false) do
      add :room_id, :string, primary_key: true, null: false
      add :principal_key, :text, primary_key: true, null: false
      add :sequence, :bigint, primary_key: true, null: false

      add :message_id,
          references(:jidoka_chat_messages,
            type: :string,
            name: :jidoka_chat_message_mentions_message_id_fkey,
            on_delete: :delete_all
          ),
          null: false
    end

    create index(:jidoka_chat_message_mentions, [:message_id])
  end

  def down do
    drop table(:jidoka_chat_message_mentions)

    drop index(:jidoka_chat_messages, [:room_id, :thread_activity_sequence],
           name: :jidoka_chat_messages_threads_activity_index
         )

    drop index(:jidoka_chat_messages, [:room_id, :reply_author_key, :sequence],
           name: :jidoka_chat_messages_reply_author_sequence_index
         )

    drop index(:jidoka_chat_messages, [:room_id, :author_key, :sequence],
           name: :jidoka_chat_messages_author_sequence_index
         )

    drop index(:jidoka_chat_messages, [:room_id, :thread_id, :sequence],
           name: :jidoka_chat_messages_thread_sequence_index
         )

    alter table(:jidoka_chat_messages) do
      remove :thread_reply_count
      remove :thread_activity_sequence
      remove :reply_author_key
      remove :author_key
      remove :reply_to_id
      remove :thread_id
    end
  end
end
