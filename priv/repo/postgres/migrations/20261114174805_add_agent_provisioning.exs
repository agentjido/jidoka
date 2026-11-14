defmodule Jidoka.Repo.Postgres.Migrations.AddAgentProvisioning do
  use Ecto.Migration

  def change do
    create table(:jidoka_agent_provisioning, primary_key: false) do
      add :agent_id, :varchar, null: false, size: 64, primary_key: true
      add :definition_fingerprint, :varchar, null: false, size: 64
      add :status, :varchar, null: false, default: "pending", size: 255
      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:jidoka_agent_provisioning, :jidoka_agent_provisioning_status,
             check: "status IN ('pending', 'ready')"
           )
  end
end
