defmodule Jidoka.Runtime.Work do
  @moduledoc false

  alias Jidoka.Repo.Sqlite

  use Jidoka.Storage.Resource,
    domain: Jidoka.Runtime.Domain,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "jidoka_runtime_work"
    repo Jidoka.Repo.Postgres
  end

  sqlite do
    table "jidoka_runtime_work"
    repo &Sqlite.ash_repo/2
  end

  actions do
    defaults [:read]
  end

  attributes do
    attribute :agent_id, :string, primary_key?: true, allow_nil?: false
    attribute :definition_id, :string, allow_nil?: false
    attribute :definition_version, :integer, allow_nil?: false
    attribute :binding_digest, :string, sensitive?: true
    attribute :work_state, :string, allow_nil?: false
    attribute :turn_id, :string
    attribute :waiting, :map, allow_nil?: false
    attribute :last_outcome, :string
    attribute :session_id, :string
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end
end
