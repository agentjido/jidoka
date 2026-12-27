defmodule Jidoka.Repo.Postgres.Migrations.AddManagedChatRooms do
  use Ecto.Migration

  def up do
    create table(:jidoka_chat_room_settings, primary_key: false) do
      add :room_id, references(:jidoka_chat_rooms, type: :string, on_delete: :delete_all),
        primary_key: true,
        null: false

      add :kind, :text, null: false
      add :owner_key, :text, null: false
      add :access, :text, null: false
      add :definition_key, :text, null: false
      add :participants, :map, null: false
      add :revision, :bigint, null: false, default: 1
    end

    create table(:jidoka_chat_memberships, primary_key: false) do
      add :room_id, references(:jidoka_chat_rooms, type: :string, on_delete: :delete_all),
        primary_key: true,
        null: false

      add :principal_key, :text, primary_key: true, null: false
      add :active, :boolean, null: false, default: true
      add :response_policy, :text, null: false, default: "manual"
    end

    create index(:jidoka_chat_memberships, [:principal_key, :active, :room_id],
             name: :jidoka_chat_memberships_principal_index
           )
  end

  def down do
    drop table(:jidoka_chat_memberships)
    drop table(:jidoka_chat_room_settings)
  end
end
