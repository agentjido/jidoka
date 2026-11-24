defmodule Jidoka.Repo.Postgres.Migrations.CreateRealms do
  use Ecto.Migration

  def change do
    create table(:jidoka_realms, primary_key: false) do
      add :id, :string, size: 64, primary_key: true, null: false
      add :config, :map, null: false
      add :archived, :boolean, default: false, null: false
      timestamps(type: :utc_datetime_usec)
    end
  end
end
