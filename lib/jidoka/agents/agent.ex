defmodule Jidoka.Agents.Agent do
  @moduledoc false

  use Jidoka.Data.Resource, domain: Jidoka.Agents.Domain

  postgres do
    table("jidoka_agents")
    repo(Jidoka.Repo)

    migration_types(
      id: {:varchar, 255},
      name: {:varchar, 255},
      activation: {:varchar, 255},
      version: :integer
    )

    migration_defaults(
      description: ~s(""),
      enabled: "false",
      activation: ~s("lazy"),
      version: "1",
      inserted_at: "nil",
      updated_at: "nil"
    )

    custom_indexes do
      index([:enabled, :activation], name: "jidoka_agents_enabled_activation_index")
    end

    check_constraints do
      check_constraint(:activation, "jidoka_agents_activation",
        check: "activation IN ('eager', 'lazy')"
      )
    end
  end

  sqlite do
    table("jidoka_agents")
    repo(Jidoka.SqliteRepo)

    migration_types(
      id: {:varchar, 255},
      name: {:varchar, 255},
      activation: {:varchar, 255},
      version: :integer
    )

    migration_defaults(
      description: ~s(""),
      enabled: "false",
      activation: ~s("lazy"),
      version: "1",
      inserted_at: "nil",
      updated_at: "nil"
    )

    custom_indexes do
      index([:enabled, :activation], name: "jidoka_agents_enabled_activation_index")
    end
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      accept([
        :id,
        :name,
        :description,
        :definition,
        :initial_state,
        :enabled,
        :activation,
        :version
      ])
    end

    update :update do
      accept([:name, :description, :definition, :initial_state, :enabled, :activation, :version])
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil?(false)
      primary_key?(true)
      constraints(max_length: 64, match: ~r/^[a-z][a-z0-9_-]*$/)
    end

    attribute :name, :string do
      allow_nil?(false)
      constraints(max_length: 200)
    end

    attribute :description, :string do
      allow_nil?(false)
      default("")
      constraints(max_length: 500, allow_empty?: true)
    end

    attribute(:definition, :map, allow_nil?: false)
    attribute(:initial_state, :map, allow_nil?: false, default: %{})
    attribute(:enabled, :boolean, allow_nil?: false, default: false)

    attribute :activation, :atom do
      allow_nil?(false)
      default(:lazy)
      constraints(one_of: [:eager, :lazy])
    end

    attribute :version, :integer do
      allow_nil?(false)
      default(1)
      constraints(min: 1)
    end

    create_timestamp(:inserted_at)
    update_timestamp(:updated_at)
  end
end
