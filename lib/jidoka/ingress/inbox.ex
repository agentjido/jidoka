defmodule Jidoka.Ingress.Inbox do
  @moduledoc false

  use Jidoka.Storage.Database.Resource, domain: Jidoka.Ingress.Domain

  postgres do
    table("jidoka_ingress_inboxes")
    repo(Jidoka.Repo.Postgres)

    migration_types(
      agent_id: {:varchar, 255},
      status: {:varchar, 255},
      current_item_id: {:varchar, 255}
    )

    migration_defaults(status: ~s("active"), inserted_at: "nil", updated_at: "nil")

    check_constraints do
      check_constraint(:status, "jidoka_ingress_inboxes_status",
        check: "status IN ('active', 'paused')"
      )
    end

    references do
      # The checked-in migration owns the cross-boundary cascade rule.
      reference(:agent, ignore?: true)
    end
  end

  sqlite do
    table("jidoka_ingress_inboxes")
    repo(&Jidoka.Repo.Sqlite.ash_repo/2)

    migration_types(
      agent_id: {:varchar, 255},
      status: {:varchar, 255},
      current_item_id: {:varchar, 255}
    )

    migration_defaults(status: ~s("active"), inserted_at: "nil", updated_at: "nil")

    references do
      # The checked-in migration owns the cross-boundary cascade rule.
      reference(:agent, ignore?: true)
    end
  end

  actions do
    defaults([:read])

    create :create do
      accept([:agent_id])
    end

    destroy :destroy

    update :update do
      accept([
        :status,
        :current_item_id,
        :lease_expires_at,
        :last_received_at,
        :last_delivered_at
      ])
    end
  end

  attributes do
    attribute :agent_id, :string do
      allow_nil?(false)
      primary_key?(true)
      public?(true)
      constraints(max_length: 64)
    end

    attribute :status, :atom do
      allow_nil?(false)
      public?(true)
      default(:active)
      constraints(one_of: [:active, :paused])
    end

    attribute(:current_item_id, :string, public?: true)
    attribute(:lease_expires_at, :utc_datetime_usec, public?: true)
    attribute(:last_received_at, :utc_datetime_usec, public?: true)
    attribute(:last_delivered_at, :utc_datetime_usec, public?: true)
    create_timestamp(:inserted_at)
    update_timestamp(:updated_at)
  end

  relationships do
    belongs_to :agent, Jidoka.Agents.Agent do
      source_attribute(:agent_id)
      destination_attribute(:id)
      define_attribute?(false)
      allow_nil?(false)
    end
  end
end
