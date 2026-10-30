defmodule Jidoka.Repo.Postgres.Migrations.AddSingleUserAuthentication do
  @moduledoc false

  use Ecto.Migration

  def up do
    execute("CREATE EXTENSION IF NOT EXISTS citext")

    create table(:jidoka_users, primary_key: false) do
      add(:id, :varchar, size: 36, null: false, primary_key: true)
      add(:account_slot, :varchar, size: 32, null: false, default: "owner")
      add(:email, :citext, null: false)
      add(:name, :varchar, size: 200)
      add(:hashed_password, :text, null: false)
      add(:inserted_at, :utc_datetime_usec, null: false)
      add(:updated_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:jidoka_users, [:account_slot], name: :jidoka_users_single_account_index))

    create(unique_index(:jidoka_users, [:email], name: :jidoka_users_unique_email_index))

    create table(:jidoka_auth_tokens, primary_key: false) do
      add(:jti, :varchar, null: false, primary_key: true)
      add(:subject, :text, null: false)
      add(:expires_at, :utc_datetime, null: false)
      add(:purpose, :varchar, null: false)
      add(:extra_data, :map)
      add(:created_at, :utc_datetime_usec, null: false)
      add(:updated_at, :utc_datetime_usec, null: false)
    end
  end

  def down do
    drop(table(:jidoka_auth_tokens))
    drop(table(:jidoka_users))
  end
end
