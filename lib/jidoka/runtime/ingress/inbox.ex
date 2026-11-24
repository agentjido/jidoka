defmodule Jidoka.Runtime.Ingress.Inbox do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Runtime.Ingress.Domain

  postgres do
    table "jidoka_ingress_inboxes"
    repo Jidoka.Repo.Postgres

    migration_types agent_id: {:varchar, 255},
                    status: {:varchar, 255},
                    current_item_id: {:varchar, 255},
                    definition_version: :integer,
                    target_version: :integer

    migration_defaults status: ~s("active"), inserted_at: "nil", updated_at: "nil"

    check_constraints do
      check_constraint :status, "jidoka_ingress_inboxes_status",
        check: "status IN ('active', 'paused')"
    end
  end

  sqlite do
    table "jidoka_ingress_inboxes"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types agent_id: {:varchar, 255},
                    status: {:varchar, 255},
                    current_item_id: {:varchar, 255},
                    definition_version: :integer,
                    target_version: :integer

    migration_defaults status: ~s("active"),
                       checkpoint_ready: "false",
                       next_sequence: "1",
                       inserted_at: "nil",
                       updated_at: "nil"
  end

  actions do
    defaults [:read]

    create :create do
      accept [:agent_id]
    end

    destroy :destroy

    update :update do
      accept [
        :status,
        :current_item_id,
        :lease_expires_at,
        :last_received_at,
        :last_delivered_at,
        :definition_version,
        :target_version,
        :checkpoint_ready,
        :next_sequence
      ]
    end
  end

  attributes do
    attribute :agent_id, :string do
      allow_nil? false
      primary_key? true
      public? true
      constraints max_length: 64
    end

    attribute :status, :atom do
      allow_nil? false
      public? true
      default :active
      constraints one_of: [:active, :paused]
    end

    attribute :current_item_id, :string, public?: true
    attribute :lease_expires_at, :utc_datetime_usec, public?: true
    attribute :last_received_at, :utc_datetime_usec, public?: true
    attribute :last_delivered_at, :utc_datetime_usec, public?: true
    attribute :definition_version, :integer
    attribute :target_version, :integer
    attribute :checkpoint_ready, :boolean, allow_nil?: false, default: false
    attribute :next_sequence, :integer, allow_nil?: false, default: 1
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    has_many :items, Jidoka.Runtime.Ingress.Item do
      source_attribute :agent_id
      destination_attribute :agent_id
    end
  end
end
