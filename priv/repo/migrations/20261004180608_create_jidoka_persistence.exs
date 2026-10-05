defmodule Jidoka.Repo.Migrations.CreateJidokaPersistence do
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
      add :version, :integer, null: false, default: 1

      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:jidoka_agents, :jidoka_agents_activation,
             check: "activation IN ('eager', 'lazy')"
           )

    create index(:jidoka_agents, [:enabled, :activation])
  end

  def down do
    drop table(:jidoka_agents)
    drop table(:jidoka_agent_events)
    Jido.Persistence.Ecto.Migration.down(version: 1)
  end
end
