defmodule Jidoka.Agents.AgentEvent do
  @moduledoc false

  @subject_type "agent"
  @created_type "agent.created"
  @revised_type "agent.revised"
  @enabled_type "agent.enabled"
  @disabled_type "agent.disabled"
  @archived_type "agent.archived"
  @activation_changed_type "agent.activation_changed"
  @definition_prepared_type "agent.definition_prepared"
  @event_version 1

  use Jidoka.Storage.Resource, domain: Jidoka.Agents.Domain

  postgres do
    table "jidoka_agent_events"
    repo Jidoka.Repo.Postgres

    migration_types subject_type: {:varchar, 255},
                    subject_id: {:varchar, 255},
                    subject_version: :integer,
                    event_type: {:varchar, 255},
                    event_version: :integer

    migration_defaults event_version: "1", inserted_at: "nil"
    identity_index_names subject_version: "jidoka_agent_events_subject_version_index"

    custom_indexes do
      index :event_type, name: "jidoka_agent_events_event_type_index"
    end
  end

  sqlite do
    table "jidoka_agent_events"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types subject_type: {:varchar, 255},
                    subject_id: {:varchar, 255},
                    subject_version: :integer,
                    event_type: {:varchar, 255},
                    event_version: :integer

    migration_defaults event_version: "1", inserted_at: "nil"
    identity_index_names subject_version: "jidoka_agent_events_subject_version_index"

    custom_indexes do
      index :event_type, name: "jidoka_agent_events_event_type_index"
    end
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :create do
      primary? true
      public? false

      accept [
        :subject_type,
        :subject_id,
        :subject_version,
        :event_type,
        :event_version,
        :data,
        :metadata
      ]
    end

    destroy :destroy do
      primary? true
      public? false
    end
  end

  attributes do
    integer_primary_key :id
    attribute :subject_type, :string, allow_nil?: false
    attribute :subject_id, :string, allow_nil?: false
    attribute :subject_version, :integer, allow_nil?: false, constraints: [min: 1]
    attribute :event_type, :string, allow_nil?: false
    attribute :event_version, :integer, allow_nil?: false, default: 1, constraints: [min: 1]
    attribute :data, :map, allow_nil?: false
    attribute :metadata, :map, allow_nil?: false, default: %{}
    create_timestamp :inserted_at
  end

  identities do
    identity :subject_version, [:subject_type, :subject_id, :subject_version]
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
