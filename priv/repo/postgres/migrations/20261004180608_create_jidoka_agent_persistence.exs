defmodule Jidoka.Repo.Postgres.Migrations.CreateJidokaAgentPersistence do
  use Ecto.Migration

  def up do
    Jido.Persistence.Ecto.Migration.up(version: 1)

    create table(:jidoka_agent_events) do
      add :subject_type, :string, null: false
      add :subject_id, :string, null: false
      add :subject_version, :integer, null: false
      add :event_type, :string, null: false
      add :event_version, :integer, null: false, default: 1
      add :data, :map, null: false
      add :metadata, :map, null: false, default: %{}

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(
             :jidoka_agent_events,
             [:subject_type, :subject_id, :subject_version],
             name: :jidoka_agent_events_subject_version_index
           )

    create index(:jidoka_agent_events, [:event_type])

    create table(:jidoka_agents, primary_key: false) do
      add :id, :string, primary_key: true
      add :name, :string, null: false
      add :description, :text, null: false, default: ""
      add :definition, :map, null: false
      add :initial_state, :map, null: false, default: %{}
      add :enabled, :boolean, null: false, default: false
      add :activation, :string, null: false, default: "lazy"
      add :stream_version, :integer, null: false, default: 1
      add :definition_version, :integer, null: false, default: 1
      add :definition_status, :string, null: false, default: "ready"

      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:jidoka_agents, :jidoka_agents_activation,
             check: "activation IN ('eager', 'lazy')"
           )

    create constraint(:jidoka_agents, :jidoka_agents_stream_version_positive,
             check: "stream_version > 0"
           )

    create constraint(:jidoka_agents, :jidoka_agents_definition_version_positive,
             check: "definition_version > 0"
           )

    create constraint(:jidoka_agents, :jidoka_agents_definition_status,
             check: "definition_status IN ('ready', 'reset_pending')"
           )

    create constraint(:jidoka_agents, :jidoka_agents_pending_disabled,
             check: "definition_status <> 'reset_pending' OR enabled = false"
           )

    create index(:jidoka_agents, [:enabled, :activation])
  end

  def down do
    drop table(:jidoka_agents)
    drop table(:jidoka_agent_events)
    Jido.Persistence.Ecto.Migration.down(version: 1)
  end
end
