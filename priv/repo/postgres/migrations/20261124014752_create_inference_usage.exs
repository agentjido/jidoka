defmodule Jidoka.Repo.Postgres.Migrations.CreateInferenceUsage do
  use Ecto.Migration

  def up do
    create table(:jidoka_inference_usage, primary_key: false) do
      add :id, :uuid, primary_key: true, null: false
      add :operation, :text, null: false
      add :provider, :text
      add :model, :text
      add :status, :text, null: false
      add :duration_us, :bigint, null: false
      add :input_tokens, :bigint
      add :output_tokens, :bigint
      add :total_tokens, :bigint
      add :cache_read_tokens, :bigint
      add :cache_write_tokens, :bigint
      add :reasoning_tokens, :bigint
      add :total_cost, :float
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create index(:jidoka_inference_usage, [:inserted_at, :id])
  end

  def down do
    drop table(:jidoka_inference_usage)
  end
end
