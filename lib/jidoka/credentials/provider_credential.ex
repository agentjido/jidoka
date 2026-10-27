defmodule Jidoka.Credentials.ProviderCredential do
  @moduledoc false

  use Jidoka.Resource,
    domain: Jidoka.Credentials.Domain,
    extensions: [AshCloak]

  postgres do
    table("jidoka_provider_credentials")
    repo(Jidoka.Repo.Postgres)

    migration_types(
      provider: {:varchar, 255},
      encrypted_api_key: :binary
    )
  end

  sqlite do
    table("jidoka_provider_credentials")
    repo(Jidoka.Repo.Sqlite)

    migration_types(
      provider: {:varchar, 255},
      encrypted_api_key: :binary
    )
  end

  cloak do
    vault(Jidoka.Credentials.Vault)
    attributes([:api_key])
  end

  actions do
    defaults([:read, :destroy])

    create :create do
      accept([:provider, :api_key])
    end

    update :replace do
      accept([:api_key])
    end
  end

  attributes do
    attribute :provider, :atom do
      allow_nil?(false)
      primary_key?(true)
      public?(true)
      constraints(one_of: [:anthropic, :google, :groq, :openai])
    end

    attribute :api_key, :string do
      allow_nil?(false)
      public?(true)
      sensitive?(true)
      constraints(min_length: 1, max_length: 16_384)
    end

    create_timestamp(:inserted_at)
    update_timestamp(:updated_at)
  end
end
