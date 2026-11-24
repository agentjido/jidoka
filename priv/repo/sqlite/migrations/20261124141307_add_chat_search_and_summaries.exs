defmodule Jidoka.Repo.Sqlite.Migrations.AddChatSearchAndSummaries do
  use Ecto.Migration

  def up do
    alter table(:jidoka_chat_messages) do
      add :search_text, :text, null: false, default: ""
    end

    flush()

    execute """
    UPDATE jidoka_chat_messages
    SET search_text = COALESCE((
      SELECT group_concat(json_extract(value, '$.text'), ' ')
      FROM json_each(payload, '$.content')
      WHERE type = 'object'
    ), '')

    """

    create table(:jidoka_chat_search, primary_key: false) do
      add :room_id, :string, primary_key: true, null: false
      add :term, :text, primary_key: true, null: false
      add :sequence, :bigint, primary_key: true, null: false

      add :message_id, references(:jidoka_chat_messages, type: :string, on_delete: :delete_all),
        null: false
    end

    create index(:jidoka_chat_search, [:message_id])
    flush()
    backfill_search("")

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
    drop table(:jidoka_chat_search)

    alter table(:jidoka_chat_messages) do
      remove :search_text
    end
  end

  defp backfill_search(after_id) do
    repo = repo()
    %{rows: rows} = repo.query!("""
    SELECT id, room_id, sequence, search_text FROM jidoka_chat_messages
    WHERE id > ? ORDER BY id LIMIT 100
    """, [after_id])

    for [id, room, sequence, text] <- rows do
      terms = text |> String.downcase() |> then(&Regex.scan(~r/[\p{L}\p{N}]+/u, &1)) |> List.flatten() |> Enum.uniq()
      Enum.chunk_every(terms, 100)
      |> Enum.each(fn batch ->
        repo.insert_all("jidoka_chat_search", Enum.map(batch, &%{
          message_id: id, room_id: room, sequence: sequence, term: &1
        }))
      end)
    end

    case List.last(rows) do
      [id | _] -> backfill_search(id)
      nil -> :ok
    end
  end
end
