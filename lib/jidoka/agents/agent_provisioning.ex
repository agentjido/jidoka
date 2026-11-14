defmodule Jidoka.Agents.AgentProvisioning do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Agents.Domain

  postgres do
    table "jidoka_agent_provisioning"
    repo Jidoka.Repo.Postgres

    migration_types agent_id: {:varchar, 64},
                    definition_fingerprint: {:varchar, 64},
                    status: {:varchar, 255}

    migration_defaults status: ~s("pending"), inserted_at: "nil", updated_at: "nil"

    check_constraints do
      check_constraint :status, "jidoka_agent_provisioning_status",
        check: "status IN ('pending', 'ready')"
    end
  end

  sqlite do
    table "jidoka_agent_provisioning"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types agent_id: {:varchar, 64},
                    definition_fingerprint: {:varchar, 64},
                    status: {:varchar, 255}

    migration_defaults status: ~s("pending"), inserted_at: "nil", updated_at: "nil"
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    create :create do
      primary? true
      public? false

      accept [:agent_id, :definition_fingerprint, :status]
    end

    update :update do
      primary? true
      public? false

      accept [:status]
    end

    destroy :destroy do
      primary? true
      public? false
    end
  end

  attributes do
    attribute :agent_id, :string do
      allow_nil? false
      primary_key? true
      constraints max_length: 64, match: ~r/^[a-z][a-z0-9_-]*$/
    end

    attribute :definition_fingerprint, :string do
      allow_nil? false
      constraints max_length: 64, min_length: 64, match: ~r/^[0-9a-f]{64}$/
    end

    attribute :status, :atom do
      allow_nil? false
      default :pending
      constraints one_of: [:pending, :ready]
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end
end
