defmodule Jidoka.Accounts.User do
  @moduledoc false

  @authentication_profile Application.compile_env!(:jidoka, :authentication).profile

  use Jidoka.Storage.Database.Resource,
    domain: Jidoka.Accounts.Domain,
    extensions: [AshAuthentication],
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "jidoka_users"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 36},
                    node_owner: :boolean,
                    name: {:varchar, 200},
                    email: :citext

    migration_defaults node_owner: "false"

    identity_wheres_to_sql single_node_owner: "node_owner = TRUE"
  end

  sqlite do
    table "jidoka_users"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 36},
                    node_owner: :boolean,
                    name: {:varchar, 200},
                    email: :citext

    migration_defaults node_owner: "false"

    skip_unique_indexes [:single_node_owner]

    custom_indexes do
      index [:node_owner],
        name: "jidoka_users_single_node_owner_index",
        unique: true,
        where: "node_owner = 1"
    end
  end

  authentication do
    domain Jidoka.Accounts.Domain

    tokens do
      enabled? true
      token_resource Jidoka.Accounts.Token
      signing_secret Jidoka.Authentication.TokenSigningSecret
      store_all_tokens? true
      require_token_presence_for_authentication? true
    end

    strategies do
      if @authentication_profile == :desktop do
        password :desktop_password do
          identity_field :email
          hashed_password_field :hashed_password
          confirmation_required? false
          register_action_name :create_account
          sign_in_tokens_enabled? true
        end
      else
        password :hosted_password do
          identity_field :email
          hashed_password_field :hashed_password
          sign_in_tokens_enabled? true
        end
      end
    end
  end

  actions do
    defaults [:read]

    read :owner do
      description "Get the user that owns this Jidoka node."
      get? true
      filter expr(node_owner == true)
    end

    create :claim_local_owner do
      accept [:email, :name]
      require_attributes [:name]
    end

    update :set_name do
      accept [:name]
      require_attributes [:name]
    end

    read :get_by_subject do
      description "Get a user from an AshAuthentication subject claim."
      argument :subject, :string, allow_nil?: false
      get? true
      prepare AshAuthentication.Preparations.FilterBySubject
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil? false
      primary_key? true
      default fn -> Ecto.UUID.generate() end
      constraints max_length: 36
    end

    attribute :node_owner, :boolean do
      allow_nil? false
      default false
      writable? false
    end

    attribute :email, :ci_string do
      allow_nil? false
      public? true
      constraints max_length: 320
    end

    attribute :name, :string do
      public? true
      constraints min_length: 1, max_length: 200
    end

    attribute :hashed_password, :string do
      allow_nil? false

      default fn ->
        secret = 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
        {:ok, hash} = AshAuthentication.BcryptProvider.hash(secret)
        hash
      end

      sensitive? true
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  identities do
    identity :single_node_owner, [:node_owner], where: expr(node_owner == true)
    identity :unique_email, [:email]
  end

  changes do
    change set_attribute(:node_owner, true),
      where: action_is([:claim_local_owner, :create_account, :register_with_hosted_password])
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
