defmodule Jidoka.Sessions.Session do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Sessions.Domain

  postgres do
    table("jidoka_sessions")
    repo(Jidoka.Repo.Postgres)

    migration_types(
      id: {:varchar, 255},
      actor_id: {:varchar, 255},
      actor_stream_version: :integer,
      actor_definition_version: :integer,
      status: {:varchar, 255},
      last_message_at_ms: :bigint
    )

    migration_defaults(
      title: ~s("New conversation"),
      status: ~s("open"),
      last_message_at_ms: "0",
      inserted_at: "nil",
      updated_at: "nil"
    )

    custom_indexes do
      index([:actor_id, :updated_at], name: "jidoka_sessions_actor_activity_index")

      index([:actor_id, :actor_definition_version],
        name: "jidoka_sessions_actor_definition_index"
      )
    end

    check_constraints do
      check_constraint(:status, "jidoka_sessions_status", check: "status IN ('open', 'closed')")

      check_constraint(:last_message_at_ms, "jidoka_sessions_last_message_at_nonnegative",
        check: "last_message_at_ms >= 0"
      )

      check_constraint(:actor_stream_version, "jidoka_sessions_actor_stream_version_positive",
        check: "actor_stream_version > 0"
      )

      check_constraint(
        :actor_definition_version,
        "jidoka_sessions_actor_definition_version_positive",
        check: "actor_definition_version > 0"
      )

      check_constraint(:closed_at, "jidoka_sessions_closed_at_status",
        check:
          "(status = 'open' AND closed_at IS NULL) OR " <>
            "(status = 'closed' AND closed_at IS NOT NULL)"
      )
    end
  end

  sqlite do
    table("jidoka_sessions")
    repo(&Jidoka.Repo.Sqlite.ash_repo/2)

    migration_types(
      id: {:varchar, 255},
      actor_id: {:varchar, 255},
      actor_stream_version: :integer,
      actor_definition_version: :integer,
      status: {:varchar, 255},
      last_message_at_ms: :bigint
    )

    migration_defaults(
      title: ~s("New conversation"),
      status: ~s("open"),
      last_message_at_ms: "0",
      inserted_at: "nil",
      updated_at: "nil"
    )

    custom_indexes do
      index([:actor_id, :updated_at], name: "jidoka_sessions_actor_activity_index")

      index([:actor_id, :actor_definition_version],
        name: "jidoka_sessions_actor_definition_index"
      )
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept([
        :id,
        :actor_id,
        :actor_stream_version,
        :actor_definition_version,
        :title,
        :status,
        :metadata,
        :last_message_at_ms
      ])
    end

    update :record_activity do
      accept([:title, :last_message_at_ms])
    end

    update :close do
      accept([])
      change(set_attribute(:status, :closed))
      change(set_attribute(:closed_at, &DateTime.utc_now/0))
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil?(false)
      primary_key?(true)
      constraints(max_length: 255, match: ~r/^session_[A-Za-z0-9_-]+$/)
    end

    attribute :actor_id, :string do
      allow_nil?(false)
      constraints(max_length: 64)
    end

    attribute :actor_stream_version, :integer do
      allow_nil?(false)
      constraints(min: 1)
    end

    attribute :actor_definition_version, :integer do
      allow_nil?(false)
      constraints(min: 1)
    end

    attribute :title, :string do
      allow_nil?(false)
      default("New conversation")
      constraints(max_length: 200)
    end

    attribute :status, :atom do
      allow_nil?(false)
      default(:open)
      constraints(one_of: [:open, :closed])
    end

    attribute(:metadata, :map, allow_nil?: false, default: %{})

    attribute :last_message_at_ms, :integer do
      allow_nil?(false)
      default(0)
      constraints(min: 0)
    end

    attribute :closed_at, :utc_datetime_usec do
      writable?(false)
    end

    create_timestamp(:inserted_at)
    update_timestamp(:updated_at)
  end
end
