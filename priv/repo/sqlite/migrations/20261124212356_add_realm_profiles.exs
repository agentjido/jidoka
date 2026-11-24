defmodule Jidoka.Repo.Sqlite.Migrations.AddRealmProfiles do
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

    rename table(:jidoka_realms), to: table(:jidoka_realms_before_profiles)
    create_realms(with_profile?: true)

    execute """
    INSERT INTO jidoka_realms (id, config, archived, inserted_at, updated_at, profile_id)
    SELECT id, config, archived, inserted_at, updated_at, 'local-files'
    FROM jidoka_realms_before_profiles
    """

    drop table(:jidoka_realms_before_profiles)
    create index(:jidoka_realms, [:profile_id])
  end

  def down do
    rename table(:jidoka_realms), to: table(:jidoka_realms_with_profiles)
    create_realms(with_profile?: false)

    execute """
    INSERT INTO jidoka_realms (id, config, archived, inserted_at, updated_at)
    SELECT id, config, archived, inserted_at, updated_at
    FROM jidoka_realms_with_profiles
    """

    drop table(:jidoka_realms_with_profiles)
    drop table(:jidoka_realm_profiles)
  end

  defp create_realms(with_profile?: with_profile?) do
    create table(:jidoka_realms, primary_key: false) do
      add :id, :string, size: 64, primary_key: true, null: false
      add :config, :map, null: false
      add :archived, :boolean, default: false, null: false
      timestamps(type: :utc_datetime_usec)

      if with_profile? do
        add :profile_id, references(:jidoka_realm_profiles, type: :string), size: 64, null: false
      end
    end
  end
end
