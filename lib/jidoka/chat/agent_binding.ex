defmodule Jidoka.Chat.AgentBinding do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Chat.Domain

  alias Jidoka.Repo.Sqlite

  postgres do
    table "jidoka_chat_agent_bindings"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 255},
                    room_id: {:varchar, 255},
                    agent_id: {:varchar, 64},
                    response_policy: {:varchar, 255},
                    status: {:varchar, 255}

    migration_defaults response_policy: ~s("mentioned"),
                       status: ~s("active"),
                       participant_ref: "%{}",
                       inserted_at: "nil",
                       updated_at: "nil"

    identity_index_names room_agent: "jidoka_chat_agent_bindings_room_agent_index"

    check_constraints do
      check_constraint :response_policy, "jidoka_chat_agent_bindings_response_policy",
        check: "response_policy IN ('always', 'mentioned', 'manual')"

      check_constraint :status, "jidoka_chat_agent_bindings_status",
        check: "status IN ('active', 'removed')"
    end

    references do
      reference :room, on_delete: :delete
    end
  end

  sqlite do
    table "jidoka_chat_agent_bindings"
    repo &Sqlite.ash_repo/2

    migration_types id: {:varchar, 255},
                    room_id: {:varchar, 255},
                    agent_id: {:varchar, 64},
                    response_policy: {:varchar, 255},
                    status: {:varchar, 255}

    migration_defaults response_policy: ~s("mentioned"),
                       status: ~s("active"),
                       participant_ref: "%{}",
                       inserted_at: "nil",
                       updated_at: "nil"

    identity_index_names room_agent: "jidoka_chat_agent_bindings_room_agent_index"

    references do
      reference :room, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [
        :id,
        :room_id,
        :agent_id,
        :participant_ref,
        :response_policy,
        :status
      ]
    end

    update :update do
      accept [:participant_ref, :response_policy, :status]
    end

    destroy :destroy do
      primary? true
      public? false
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil? false
      primary_key? true
      public? true
      constraints max_length: 255
    end

    attribute :room_id, :string, allow_nil?: false, public?: true

    attribute :agent_id, :string do
      allow_nil? false
      public? true
      constraints max_length: 64
    end

    attribute :participant_ref, :map, allow_nil?: false, public?: true, default: %{}

    attribute :response_policy, :atom do
      allow_nil? false
      public? true
      default :mentioned
      constraints one_of: [:always, :mentioned, :manual]
    end

    attribute :status, :atom do
      allow_nil? false
      public? true
      default :active
      constraints one_of: [:active, :removed]
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  identities do
    identity :room_agent, [:room_id, :agent_id]
  end

  relationships do
    belongs_to :room, Jidoka.Chat.Room do
      source_attribute :room_id
      destination_attribute :id
      define_attribute? false
      allow_nil? false
    end
  end
end
