defmodule Jidoka.Realm.Profile do
  @moduledoc false

  alias Jidoka.Repo.Sqlite

  use Jidoka.Storage.Resource,
    domain: Jidoka.Realm.Domain,
    authorizers: [Ash.Policy.Authorizer]

  @default_id "local-files"

  @doc "Returns the ID of the default Realm profile."
  def default_id, do: @default_id

  postgres do
    table "jidoka_realm_profiles"
    repo Jidoka.Repo.Postgres
  end

  sqlite do
    table "jidoka_realm_profiles"
    repo &Sqlite.ash_repo/2
  end

  actions do
    defaults [:read]

    create :define do
      accept [:id, :name, :provider, :config]
    end

    update :configure do
      accept [:name, :config]
    end
  end

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false
    attribute :name, :string, allow_nil?: false
    attribute :provider, :string, allow_nil?: false
    attribute :config, :map, allow_nil?: false
    timestamps()
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end
end
