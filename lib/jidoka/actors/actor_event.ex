defmodule Jidoka.Actors.ActorEvent do
  @moduledoc false

  @subject_type "actor"
  @created_type "actor.created"
  @revised_type "actor.revised"
  @enabled_type "actor.enabled"
  @disabled_type "actor.disabled"
  @archived_type "actor.archived"
  @activation_changed_type "actor.activation_changed"
  @definition_prepared_type "actor.definition_prepared"
  @event_version 1

  use Jidoka.Storage.Resource, domain: Jidoka.Actors.Domain

  postgres do
    table("jidoka_actor_events")
    repo(Jidoka.Repo.Postgres)

    migration_types(
      subject_type: {:varchar, 255},
      subject_id: {:varchar, 255},
      subject_version: :integer,
      event_type: {:varchar, 255},
      event_version: :integer
    )

    migration_defaults(event_version: "1", inserted_at: "nil")
    identity_index_names(subject_version: "jidoka_actor_events_subject_version_index")

    custom_indexes do
      index(:event_type, name: "jidoka_actor_events_event_type_index")
    end
  end

  sqlite do
    table("jidoka_actor_events")
    repo(&Jidoka.Repo.Sqlite.ash_repo/2)

    migration_types(
      subject_type: {:varchar, 255},
      subject_id: {:varchar, 255},
      subject_version: :integer,
      event_type: {:varchar, 255},
      event_version: :integer
    )

    migration_defaults(event_version: "1", inserted_at: "nil")
    identity_index_names(subject_version: "jidoka_actor_events_subject_version_index")

    custom_indexes do
      index(:event_type, name: "jidoka_actor_events_event_type_index")
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept([
        :subject_type,
        :subject_id,
        :subject_version,
        :event_type,
        :event_version,
        :data,
        :metadata
      ])
    end
  end

  attributes do
    integer_primary_key(:id)
    attribute(:subject_type, :string, allow_nil?: false)
    attribute(:subject_id, :string, allow_nil?: false)
    attribute(:subject_version, :integer, allow_nil?: false, constraints: [min: 1])
    attribute(:event_type, :string, allow_nil?: false)
    attribute(:event_version, :integer, allow_nil?: false, default: 1, constraints: [min: 1])
    attribute(:data, :map, allow_nil?: false)
    attribute(:metadata, :map, allow_nil?: false, default: %{})
    create_timestamp(:inserted_at)
  end

  identities do
    identity(:subject_version, [:subject_type, :subject_id, :subject_version])
  end

  @doc false
  def subject_type, do: @subject_type

  @doc false
  def created_type, do: @created_type

  @doc false
  def revised_type, do: @revised_type

  @doc false
  def enabled_type, do: @enabled_type

  @doc false
  def disabled_type, do: @disabled_type

  @doc false
  def archived_type, do: @archived_type

  @doc false
  def activation_changed_type, do: @activation_changed_type

  @doc false
  def definition_prepared_type, do: @definition_prepared_type

  @doc false
  def event_version, do: @event_version
end
