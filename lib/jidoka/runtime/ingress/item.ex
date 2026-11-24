defmodule Jidoka.Runtime.Ingress.Item do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Runtime.Ingress.Domain

  @states [:available, :claimed, :completed, :dead_letter, :discarded]

  postgres do
    table "jidoka_ingress_items"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 255},
                    agent_id: {:varchar, 255},
                    signal_id: {:varchar, 255},
                    signal_type: {:varchar, 255},
                    state: {:varchar, 255},
                    attempt_count: :integer,
                    claim_id: {:varchar, 255},
                    failure_code: {:varchar, 255},
                    definition_version: :integer,
                    session_id: {:varchar, 255}

    migration_defaults state: ~s("available"),
                       attempt_count: "0",
                       inserted_at: "nil",
                       updated_at: "nil"

    identity_index_names signal_identity: "jidoka_ingress_items_signal_identity_index"

    custom_indexes do
      index [:agent_id, :sequence],
        name: "jidoka_ingress_items_agent_id_sequence_index",
        unique: true

      index [:session_id, :state], name: "jidoka_ingress_items_session_id_state_index"

      index [:state, :available_at, :agent_id],
        name: "jidoka_ingress_items_runnable_index"

      index [:claim_id],
        name: "jidoka_ingress_items_claim_index",
        unique: true,
        where: "claim_id IS NOT NULL"
    end

    check_constraints do
      check_constraint :state, "jidoka_ingress_items_state",
        check: "state IN ('available', 'claimed', 'completed', 'dead_letter', 'discarded')"

      check_constraint :attempt_count, "jidoka_ingress_items_attempt_count_nonnegative",
        check: "attempt_count >= 0"
    end

    references do
      reference :inbox, on_delete: :delete
    end
  end

  sqlite do
    table "jidoka_ingress_items"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 255},
                    agent_id: {:varchar, 255},
                    signal_id: {:varchar, 255},
                    signal_type: {:varchar, 255},
                    state: {:varchar, 255},
                    attempt_count: :integer,
                    claim_id: {:varchar, 255},
                    failure_code: {:varchar, 255},
                    definition_version: :integer

    migration_defaults state: ~s("available"),
                       attempt_count: "0",
                       ack_pending: "false",
                       inserted_at: "nil",
                       updated_at: "nil"

    identity_index_names signal_identity: "jidoka_ingress_items_signal_identity_index"

    custom_indexes do
      index [:agent_id, :sequence],
        name: "jidoka_ingress_items_agent_id_sequence_index",
        unique: true

      index [:session_id, :state], name: "jidoka_ingress_items_session_id_state_index"

      index [:state, :available_at, :agent_id],
        name: "jidoka_ingress_items_runnable_index"

      index [:claim_id],
        name: "jidoka_ingress_items_claim_index",
        unique: true,
        where: "claim_id IS NOT NULL"
    end

    references do
      reference :inbox, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [
        :id,
        :agent_id,
        :signal_id,
        :signal_source,
        :signal_type,
        :signal_subject,
        :envelope,
        :state,
        :attempt_count,
        :available_at,
        :failure_code,
        :failure_details,
        :received_at,
        :definition_version,
        :sequence,
        :session_id
      ]
    end

    update :transition do
      require_atomic? false
      atomic_upgrade? false

      accept [
        :state,
        :attempt_count,
        :available_at,
        :claim_id,
        :claimed_until,
        :failure_code,
        :failure_details,
        :completed_at,
        :delivery,
        :ack_pending
      ]
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil? false
      primary_key? true
      public? true
      constraints max_length: 255
    end

    attribute :agent_id, :string, allow_nil?: false, public?: true
    attribute :signal_id, :string, allow_nil?: false, public?: true
    attribute :signal_source, :string, allow_nil?: false, public?: true
    attribute :signal_type, :string, allow_nil?: false, public?: true
    attribute :signal_subject, :string, public?: true
    attribute :envelope, :map, allow_nil?: false, public?: true

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :available
      constraints one_of: @states
    end

    attribute :attempt_count, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
    end

    attribute :available_at, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :claim_id, :string, public?: true
    attribute :claimed_until, :utc_datetime_usec, public?: true
    attribute :failure_code, :string, public?: true
    attribute :failure_details, :map, allow_nil?: false, public?: true, default: %{}
    attribute :received_at, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :completed_at, :utc_datetime_usec, public?: true
    attribute :definition_version, :integer
    attribute :sequence, :integer
    attribute :session_id, :string
    attribute :delivery, :map
    attribute :ack_pending, :boolean, allow_nil?: false, default: false
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  identities do
    identity :signal_identity, [:agent_id, :signal_source, :signal_id]
  end

  relationships do
    belongs_to :inbox, Jidoka.Runtime.Ingress.Inbox do
      source_attribute :agent_id
      destination_attribute :agent_id
      define_attribute? false
      allow_nil? false
    end
  end
end
