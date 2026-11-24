defmodule Jidoka.Runtime.Ingress.LifecycleEntry do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Runtime.Ingress.Domain

  postgres do
    table "jidoka_ingress_lifecycle_entries"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 255},
                    item_id: {:varchar, 255},
                    transition: {:varchar, 255},
                    from_state: {:varchar, 255},
                    to_state: {:varchar, 255}

    migration_defaults inserted_at: "nil"

    custom_indexes do
      index [:item_id, :inserted_at], name: "jidoka_ingress_lifecycle_item_history_index"
    end

    references do
      reference :item, on_delete: :delete
    end
  end

  sqlite do
    table "jidoka_ingress_lifecycle_entries"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 255},
                    item_id: {:varchar, 255},
                    transition: {:varchar, 255},
                    from_state: {:varchar, 255},
                    to_state: {:varchar, 255}

    migration_defaults inserted_at: "nil"

    custom_indexes do
      index [:item_id, :inserted_at], name: "jidoka_ingress_lifecycle_item_history_index"
    end

    references do
      reference :item, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [:id, :item_id, :transition, :from_state, :to_state, :reason, :metadata]
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil? false
      primary_key? true
      constraints max_length: 255
    end

    attribute :item_id, :string, allow_nil?: false, public?: true
    attribute :transition, :string, allow_nil?: false, public?: true
    attribute :from_state, :string, public?: true
    attribute :to_state, :string, allow_nil?: false, public?: true
    attribute :reason, :string, public?: true
    attribute :metadata, :map, allow_nil?: false, public?: true, default: %{}
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :item, Jidoka.Runtime.Ingress.Item do
      source_attribute :item_id
      destination_attribute :id
      define_attribute? false
      allow_nil? false
    end
  end
end
