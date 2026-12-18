defmodule Jidoka.Agents.Revision do
  @moduledoc false

  alias Jidoka.Repo.Sqlite

  use Jidoka.Storage.Resource,
    domain: Jidoka.Agents.Domain,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "jidoka_agent_revision"
    repo Jidoka.Repo.Postgres
  end

  sqlite do
    table "jidoka_agent_revision"
    repo &Sqlite.ash_repo/2
  end

  actions do
    defaults [:read]

    create :append do
      accept [:agent_id, :version, :document, :restored_from, :inference_connection_id]
    end
  end

  attributes do
    attribute :agent_id, :string, primary_key?: true, allow_nil?: false
    attribute :version, :integer, primary_key?: true, allow_nil?: false, constraints: [min: 1]
    attribute :inference_connection_id, :string
    attribute :document, :map, allow_nil?: false
    attribute :restored_from, :integer, constraints: [min: 1]
    create_timestamp :inserted_at
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end
end
