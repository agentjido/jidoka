defmodule Jidoka.Inference.Usage.Request do
  @moduledoc false

  alias Jidoka.Repo.Sqlite

  use Jidoka.Storage.Resource,
    domain: Jidoka.Inference.Usage.Domain,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "jidoka_inference_usage"
    repo Jidoka.Repo.Postgres

    migration_types duration_us: :bigint,
                    input_tokens: :bigint,
                    output_tokens: :bigint,
                    total_tokens: :bigint,
                    cache_read_tokens: :bigint,
                    cache_write_tokens: :bigint,
                    reasoning_tokens: :bigint
  end

  sqlite do
    table "jidoka_inference_usage"
    repo &Sqlite.ash_repo/2
  end

  actions do
    defaults [:read]

    create :record do
      accept [
        :id,
        :operation,
        :provider,
        :connection_id,
        :connection_version,
        :model,
        :status,
        :duration_us,
        :input_tokens,
        :output_tokens,
        :total_tokens,
        :cache_read_tokens,
        :cache_write_tokens,
        :reasoning_tokens,
        :total_cost
      ]

      upsert? true
      upsert_fields []
    end
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, allow_nil?: false
    attribute :operation, :string, allow_nil?: false
    attribute :provider, :string
    attribute :connection_id, :string
    attribute :connection_version, :integer
    attribute :model, :string
    attribute :status, :atom, allow_nil?: false, constraints: [one_of: [:ok, :error, :cancelled]]
    attribute :duration_us, :integer, allow_nil?: false
    attribute :input_tokens, :integer
    attribute :output_tokens, :integer
    attribute :total_tokens, :integer
    attribute :cache_read_tokens, :integer
    attribute :cache_write_tokens, :integer
    attribute :reasoning_tokens, :integer
    attribute :total_cost, :float
    create_timestamp :inserted_at
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end
end
