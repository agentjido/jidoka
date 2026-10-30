defmodule Jidoka.Repo.Postgres.Migrations.AddStorageCredentials do
  use Ecto.Migration

  def up do
    create table(:jidoka_storage_credentials, primary_key: false) do
      add :name, :varchar, null: false, size: 255, primary_key: true
      add :encrypted_access_key_id, :binary, null: false
      add :encrypted_secret_access_key, :binary, null: false
      add :encrypted_session_token, :binary

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
    end
  end

  def down do
    drop table(:jidoka_storage_credentials)
  end
end
