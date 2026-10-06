defmodule Jidoka.Agents.AgentEvent do
  @moduledoc false

  @subject_type "agent"
  @created_type "agent.created"
  @started_type "agent.started"
  @event_version 1

  use Jidoka.Data.Resource, domain: Jidoka.Agents.Domain

  postgres do
    table("jidoka_agent_events")
    repo(Jidoka.Repo)

    migration_types(
      subject_type: {:varchar, 255},
      subject_id: {:varchar, 255},
      subject_version: :integer,
      event_type: {:varchar, 255},
      event_version: :integer
    )

    migration_defaults(event_version: "1", inserted_at: "nil")
    identity_index_names(subject_version: "jidoka_agent_events_subject_version_index")

    custom_indexes do
      index(:event_type, name: "jidoka_agent_events_event_type_index")
    end
  end

  sqlite do
    table("jidoka_agent_events")
    repo(Jidoka.SqliteRepo)

    migration_types(
      subject_type: {:varchar, 255},
      subject_id: {:varchar, 255},
      subject_version: :integer,
      event_type: {:varchar, 255},
      event_version: :integer
    )

    migration_defaults(event_version: "1", inserted_at: "nil")
    identity_index_names(subject_version: "jidoka_agent_events_subject_version_index")

    custom_indexes do
      index(:event_type, name: "jidoka_agent_events_event_type_index")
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
  def started_type, do: @started_type

  @doc false
  def event_version, do: @event_version
end
