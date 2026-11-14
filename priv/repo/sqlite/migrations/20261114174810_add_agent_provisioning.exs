defmodule Jidoka.Repo.Sqlite.Migrations.AddAgentProvisioning do
  use Ecto.Migration

  def change do
    create table(:jidoka_agent_provisioning, primary_key: false) do
      add :agent_id, :varchar, null: false, size: 64, primary_key: true
      add :definition_fingerprint, :varchar, null: false, size: 64

      add :status, :varchar,
        null: false,
        default: "pending",
        size: 255,
        check: %{name: "jidoka_agent_provisioning_status", expr: "status IN ('pending', 'ready')"}

      timestamps(type: :utc_datetime_usec)
    end
  end
end
