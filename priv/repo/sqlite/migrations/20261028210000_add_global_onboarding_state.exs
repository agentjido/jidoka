defmodule Jidoka.Repo.Sqlite.Migrations.AddGlobalOnboardingState do
  @moduledoc false

  use Ecto.Migration

  def up do
    create table(:jidoka_onboarding_states, primary_key: false) do
      add(:id, :varchar,
        size: 32,
        null: false,
        default: "global",
        primary_key: true,
        check: %{name: "jidoka_onboarding_states_global_id", expr: "id = 'global'"}
      )

      add(:phase, :varchar,
        size: 32,
        null: false,
        default: "welcome",
        check: %{
          name: "jidoka_onboarding_states_phase",
          expr:
            "phase IN ('welcome', 'owner_required', 'connection_required', 'provisioning', 'complete')"
        }
      )

      add(:agent_name, :varchar, size: 200, null: false, default: "Jido")
      add(:started_at, :utc_datetime_usec)
      add(:scan_completed_at, :utc_datetime_usec)

      add(:connection_source, :varchar,
        size: 32,
        check: %{
          name: "jidoka_onboarding_states_connection_source",
          expr:
            "connection_source IS NULL OR connection_source IN ('environment', 'stored', 'local')"
        }
      )

      add(:connection_provider, :varchar, size: 255)

      add(:connection_model, :varchar,
        size: 512,
        check: %{
          name: "jidoka_onboarding_states_connection_complete",
          expr:
            "(connection_source IS NULL AND connection_provider IS NULL AND connection_model IS NULL) OR " <>
              "(connection_source IS NOT NULL AND connection_provider IS NOT NULL AND connection_model IS NOT NULL)"
        }
      )

      add(:connection_verified_at, :utc_datetime_usec)
      add(:completed_at, :utc_datetime_usec)
      timestamps(type: :utc_datetime_usec)
    end
  end

  def down do
    drop(table(:jidoka_onboarding_states))
  end
end
