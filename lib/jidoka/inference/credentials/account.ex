defmodule Jidoka.Inference.Credentials.Account do
  @moduledoc false

  alias Jidoka.Repo.Sqlite

  use Jidoka.Storage.Resource,
    domain: Jidoka.Inference.Credentials.Domain,
    extensions: [AshCloak]

  postgres do
    table "jidoka_inference_connections"
    repo Jidoka.Repo.Postgres
  end

  sqlite do
    table "jidoka_inference_connections"
    repo &Sqlite.ash_repo/2
  end

  cloak do
    vault Jidoka.Vault
    attributes [:api_key]
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      accept [:id, :name, :model, :api_key]
    end

    update :rotate do
      accept [:api_key]
      require_atomic? false
    end
  end

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false
    attribute :name, :string, allow_nil?: false, constraints: [max_length: 80]
    attribute :model, :string, allow_nil?: false, constraints: [max_length: 255]

    attribute :api_key, :string,
      sensitive?: true,
      allow_nil?: false,
      constraints: [max_length: 16_384]

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end
end
