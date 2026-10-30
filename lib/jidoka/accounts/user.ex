defmodule Jidoka.Accounts.User do
  @moduledoc false

  @authentication_profile Application.compile_env!(:jidoka, :authentication).profile

  use Jidoka.Storage.Database.Resource,
    domain: Jidoka.Accounts.Domain,
    extensions: [AshAuthentication],
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table("jidoka_users")
    repo(Jidoka.Repo.Postgres)

    migration_types(
      id: {:varchar, 36},
      account_slot: {:varchar, 32},
      name: {:varchar, 200},
      email: :citext
    )
  end

  sqlite do
    table("jidoka_users")
    repo(&Jidoka.Repo.Sqlite.ash_repo/2)

    migration_types(
      id: {:varchar, 36},
      account_slot: {:varchar, 32},
      name: {:varchar, 200},
      email: :citext
    )
  end

  authentication do
    domain(Jidoka.Accounts.Domain)

    tokens do
      enabled?(true)
      token_resource(Jidoka.Accounts.Token)
      signing_secret(Jidoka.Accounts.AuthenticationSecrets)
      store_all_tokens?(true)
      require_token_presence_for_authentication?(true)
    end

    strategies do
      if @authentication_profile == :desktop do
        password :desktop_password do
          identity_field(:email)
          hashed_password_field(:hashed_password)
          confirmation_required?(false)
          register_action_name(:create_account)
          sign_in_tokens_enabled?(true)
        end
      else
        password :hosted_password do
          identity_field(:email)
          hashed_password_field(:hashed_password)
          sign_in_tokens_enabled?(true)
        end
      end
    end
  end

  actions do
    defaults([:read])

    create :claim_local_owner do
      accept([:email, :name])
    end

    update :set_name do
      accept([:name])
    end

    update :complete_onboarding do
      accept([])
      change(set_attribute(:onboarding_completed_at, &DateTime.utc_now/0))
    end

    read :get_by_subject do
      description("Get a user from an AshAuthentication subject claim.")
      argument(:subject, :string, allow_nil?: false)
      get?(true)
      prepare(AshAuthentication.Preparations.FilterBySubject)
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil?(false)
      primary_key?(true)
      default(fn -> Ecto.UUID.generate() end)
      constraints(max_length: 36)
    end

    attribute :account_slot, :string do
      allow_nil?(false)
      default("owner")
      writable?(false)
      constraints(max_length: 32)
    end

    attribute :email, :ci_string do
      allow_nil?(false)
      public?(true)
      constraints(max_length: 320)
    end

    attribute :name, :string do
      public?(true)
      constraints(min_length: 1, max_length: 200)
    end

    attribute :hashed_password, :string do
      allow_nil?(false)

      default(fn ->
        secret = 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
        {:ok, hash} = AshAuthentication.BcryptProvider.hash(secret)
        hash
      end)

      sensitive?(true)
    end

    attribute :onboarding_completed_at, :utc_datetime_usec do
      public?(true)
      writable?(false)
    end

    create_timestamp(:inserted_at)
    update_timestamp(:updated_at)
  end

  identities do
    identity(:single_account, [:account_slot])
    identity(:unique_email, [:email])
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if(always())
    end

    policy always() do
      forbid_if(always())
    end
  end
end
