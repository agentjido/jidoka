defmodule Jidoka.Repo.Postgres.Migrations.AddRealmProfiles do
  use Ecto.Migration

  def up do
    create table(:jidoka_realm_profiles, primary_key: false) do
      add :id, :string, size: 64, primary_key: true, null: false
      add :name, :string, size: 100, null: false
      add :provider, :string, size: 64, null: false
      add :config, :map, null: false
      timestamps(type: :utc_datetime_usec)
    end

    execute """
    INSERT INTO jidoka_realm_profiles (id, name, provider, config, inserted_at, updated_at)
    VALUES ('local-files', 'Local files', 'local', '{"access":"read_write"}',
            CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    """

    alter table(:jidoka_realms) do
      add :profile_id, references(:jidoka_realm_profiles, type: :string), size: 64
    end

    execute "UPDATE jidoka_realms SET profile_id = 'local-files'"

    execute "ALTER TABLE jidoka_realms ALTER COLUMN profile_id SET NOT NULL"

    create index(:jidoka_realms, [:profile_id])
  end

  def down do
    drop index(:jidoka_realms, [:profile_id])

    alter table(:jidoka_realms) do
      remove :profile_id
    end

    drop table(:jidoka_realm_profiles)
  end
end
