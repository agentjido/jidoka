defmodule Jidoka.Agents.Agent do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Agents.Domain

  postgres do
    table "jidoka_agents"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 255},
                    name: {:varchar, 255},
                    activation: {:varchar, 255},
                    stream_version: :integer,
                    definition_version: :integer,
                    definition_status: {:varchar, 255}

    migration_defaults description: ~s(""),
                       enabled: "false",
                       activation: ~s("lazy"),
                       stream_version: "1",
                       definition_version: "1",
                       definition_status: ~s("ready"),
                       inserted_at: "nil",
                       updated_at: "nil"

    custom_indexes do
      index [:enabled, :activation], name: "jidoka_agents_enabled_activation_index"
    end

    check_constraints do
      check_constraint :activation, "jidoka_agents_activation",
        check: "activation IN ('eager', 'lazy')"

      check_constraint :stream_version, "jidoka_agents_stream_version_positive",
        check: "stream_version > 0"

      check_constraint :definition_version, "jidoka_agents_definition_version_positive",
        check: "definition_version > 0"

      check_constraint :definition_status, "jidoka_agents_definition_status",
        check: "definition_status IN ('ready', 'reset_pending')"

      check_constraint :definition_status, "jidoka_agents_pending_disabled",
        check: "definition_status <> 'reset_pending' OR enabled = false"
    end
  end

  sqlite do
    table "jidoka_agents"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 255},
                    name: {:varchar, 255},
                    activation: {:varchar, 255},
                    stream_version: :integer,
                    definition_version: :integer,
                    definition_status: {:varchar, 255}

    migration_defaults description: ~s(""),
                       enabled: "false",
                       activation: ~s("lazy"),
                       stream_version: "1",
                       definition_version: "1",
                       definition_status: ~s("ready"),
                       inserted_at: "nil",
                       updated_at: "nil"

    custom_indexes do
      index [:enabled, :activation], name: "jidoka_agents_enabled_activation_index"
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
        :id,
        :name,
        :description,
        :definition,
        :initial_state,
        :enabled,
        :activation,
        :stream_version,
        :definition_version,
        :definition_status
      ]
    end

    update :update do
      primary? true
      public? false

      accept [
        :name,
        :description,
        :definition,
        :initial_state,
        :enabled,
        :activation,
        :stream_version,
        :definition_version,
        :definition_status
      ]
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
      constraints max_length: 64, match: ~r/^[a-z][a-z0-9_-]*$/
    end

    attribute :name, :string do
      allow_nil? false
      constraints max_length: 200
    end

    attribute :description, :string do
      allow_nil? false
      default ""
      constraints max_length: 500, allow_empty?: true
    end

    attribute :definition, :map, allow_nil?: false
    attribute :initial_state, :map, allow_nil?: false, default: %{}
    attribute :enabled, :boolean, allow_nil?: false, default: false

    attribute :activation, :atom do
      allow_nil? false
      default :lazy
      constraints one_of: [:eager, :lazy]
    end

    attribute :stream_version, :integer do
      allow_nil? false
      default 1
      constraints min: 1
    end

    attribute :definition_version, :integer do
      allow_nil? false
      default 1
      constraints min: 1
    end

    attribute :definition_status, :atom do
      allow_nil? false
      default :ready
      constraints one_of: [:ready, :reset_pending]
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end
end
