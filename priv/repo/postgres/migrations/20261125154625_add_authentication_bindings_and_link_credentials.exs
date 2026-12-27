defmodule Jidoka.Repo.Postgres.Migrations.AddAuthenticationBindingsAndLinkCredentials do
  use Ecto.Migration

  def up do
    create table(:jidoka_identity_bindings, primary_key: false) do
      add :id, :uuid, primary_key: true, null: false
      add :strategy, :text, null: false
      add :subject, :text, null: false
      add :user_id, references(:jidoka_users, type: :string), size: 36, null: false
      add :access_token, :text
      add :access_token_expires_at, :utc_datetime_usec
      add :refresh_token, :text
      add :revoked_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:jidoka_identity_bindings, [:strategy, :subject],
             name: :jidoka_identity_bindings_unique_subject_index
           )

    create unique_index(:jidoka_identity_bindings, [:user_id, :strategy],
             name: :jidoka_identity_bindings_one_per_namespace_index
           )

    create table(:jidoka_link_credentials, primary_key: false) do
      add :id, :uuid, primary_key: true, null: false
      add :owner_id, :string, size: 36, null: false
      add :binding_id, :uuid
      add :label, :text, null: false
      add :transport, :text, null: false
      add :grants, :map, null: false
      add :digest, :binary, null: false
      add :expires_at, :utc_datetime_usec, null: false
      add :revoked_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create index(:jidoka_link_credentials, [:owner_id])
  end

  def down do
    drop table(:jidoka_link_credentials)
    drop table(:jidoka_identity_bindings)
  end
end
