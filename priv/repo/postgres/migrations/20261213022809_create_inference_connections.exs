defmodule Jidoka.Repo.Postgres.Migrations.CreateInferenceConnections do
  use Ecto.Migration

  def up do
    create table(:jidoka_inference_connections, primary_key: false) do
      add :id, :string, primary_key: true, null: false
      add :name, :string, null: false
      add :model, :string, null: false
      add :encrypted_api_key, :binary, null: false
      timestamps(type: :utc_datetime_usec)
    end

    # Keep the reference after revocation. A missing account must fail closed.
    alter table(:jidoka_agent_revision) do
      add :inference_connection_id, :string
    end
  end

  def down do
    alter table(:jidoka_agent_revision) do
      remove :inference_connection_id
    end

    drop table(:jidoka_inference_connections)
  end
end
