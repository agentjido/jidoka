defmodule Jidoka.Repo.Postgres.Migrations.AddChatSearchAndSummaries do
  use Ecto.Migration

  def up do
    alter table(:jidoka_chat_messages) do
      add :search_text, :text, null: false, default: ""
    end

    flush()

    execute """
    UPDATE jidoka_chat_messages
    SET search_text = COALESCE((
      SELECT string_agg(block ->> 'text', ' ')
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(payload -> 'content') = 'array' THEN payload -> 'content' ELSE '[]'::jsonb END) AS block
    ), '')

    """

    execute """
    CREATE INDEX jidoka_chat_messages_full_text_index ON jidoka_chat_messages
    USING GIN (to_tsvector('simple', search_text))
    """

    create table(:jidoka_chat_summaries, primary_key: false) do
      add :room_id, references(:jidoka_chat_rooms, type: :string, on_delete: :delete_all),
        primary_key: true,
        null: false

      add :scope, :string, primary_key: true, null: false
      add :revision, :bigint, primary_key: true, null: false
      add :first_sequence, :bigint, null: false
      add :last_sequence, :bigint, null: false
      add :text, :text, null: false
      add :sources, :map, null: false
    end
  end

  def down do
    drop table(:jidoka_chat_summaries)
    execute "DROP INDEX jidoka_chat_messages_full_text_index"

    alter table(:jidoka_chat_messages) do
      remove :search_text
    end
  end
end
