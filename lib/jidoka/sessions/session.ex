defmodule Jidoka.Sessions.Session do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Sessions.Domain

  postgres do
    table("jidoka_sessions")
    repo(Jidoka.Repo.Postgres)

    migration_types(
      id: {:varchar, 255},
      actor_id: {:varchar, 255},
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
    end

    check_constraints do
      check_constraint(:status, "jidoka_sessions_status", check: "status IN ('open', 'closed')")

      check_constraint(:last_message_at_ms, "jidoka_sessions_last_message_at_nonnegative",
        check: "last_message_at_ms >= 0"
      )
    end
  end

  sqlite do
    table("jidoka_sessions")
    repo(&Jidoka.Repo.Sqlite.ash_repo/2)

    migration_types(
      id: {:varchar, 255},
      actor_id: {:varchar, 255},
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
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept([:id, :actor_id, :title, :status, :metadata, :last_message_at_ms])
    end

    update :record_activity do
      accept([:title, :last_message_at_ms])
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

    create_timestamp(:inserted_at)
    update_timestamp(:updated_at)
  end
end
