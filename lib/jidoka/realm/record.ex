defmodule Jidoka.Realm.Record do
  @moduledoc false

  alias Jidoka.Repo.Sqlite

  use Jidoka.Storage.Resource,
    domain: Jidoka.Realm.Domain,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "jidoka_realms"
    repo Jidoka.Repo.Postgres
  end

  sqlite do
    table "jidoka_realms"
    repo &Sqlite.ash_repo/2
  end

  actions do
    defaults [:read]

    create :define do
      accept [:id, :profile_id, :config]
    end

    update :configure do
      accept [:config]
    end

    update :set_archived do
      accept [:archived]
    end
  end

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false
    attribute :profile_id, :string, allow_nil?: false
    attribute :config, :map, allow_nil?: false
    attribute :archived, :boolean, allow_nil?: false, default: false
    timestamps()
  end

  relationships do
    belongs_to :profile, Jidoka.Realm.Profile do
      source_attribute :profile_id
      define_attribute? false
      allow_nil? false
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end
end
