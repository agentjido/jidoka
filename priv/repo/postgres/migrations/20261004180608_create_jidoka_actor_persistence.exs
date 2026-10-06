defmodule Jidoka.Repo.Postgres.Migrations.CreateJidokaActorPersistence do
  use Ecto.Migration

  def up do
    Jido.Persistence.Ecto.Migration.up(version: 1)

    create table(:jidoka_actor_events) do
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
             :jidoka_actor_events,
             [:subject_type, :subject_id, :subject_version],
             name: :jidoka_actor_events_subject_version_index
           )

    create index(:jidoka_actor_events, [:event_type])

    create table(:jidoka_actors, primary_key: false) do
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

    create constraint(:jidoka_actors, :jidoka_actors_activation,
             check: "activation IN ('eager', 'lazy')"
           )

    create constraint(:jidoka_actors, :jidoka_actors_stream_version_positive,
             check: "stream_version > 0"
           )

    create constraint(:jidoka_actors, :jidoka_actors_definition_version_positive,
             check: "definition_version > 0"
           )

    create constraint(:jidoka_actors, :jidoka_actors_definition_status,
             check: "definition_status IN ('ready', 'reset_pending')"
           )

    create constraint(:jidoka_actors, :jidoka_actors_pending_disabled,
             check: "definition_status <> 'reset_pending' OR enabled = false"
           )

    create index(:jidoka_actors, [:enabled, :activation])
  end

  def down do
    drop table(:jidoka_actors)
    drop table(:jidoka_actor_events)
    Jido.Persistence.Ecto.Migration.down(version: 1)
  end
end
