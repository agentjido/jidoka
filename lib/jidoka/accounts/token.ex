defmodule Jidoka.Accounts.Token do
  @moduledoc false

  alias Jidoka.Repo.Sqlite

  use Jidoka.Storage.Resource,
    domain: Jidoka.Accounts.Domain,
    extensions: [AshAuthentication.TokenResource],
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "jidoka_auth_tokens"
    repo Jidoka.Repo.Postgres
    migration_types jti: :varchar, purpose: :varchar
  end

  sqlite do
    table "jidoka_auth_tokens"
    repo &Sqlite.ash_repo/2
    migration_types jti: :varchar, purpose: :varchar
  end

  actions do
    defaults [:read]
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end

    policy always() do
      forbid_if always()
    end
  end
end
