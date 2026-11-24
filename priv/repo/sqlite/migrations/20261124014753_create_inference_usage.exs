defmodule Jidoka.Repo.Sqlite.Migrations.CreateInferenceUsage do
  use Ecto.Migration

  def change do
    create table(:jidoka_inference_usage, primary_key: false) do
      add :id, :uuid, primary_key: true, null: false
      add :operation, :text, null: false
      add :provider, :text
      add :model, :text
      add :status, :text, null: false
      add :duration_us, :integer, null: false
      add :input_tokens, :integer
      add :output_tokens, :integer
      add :total_tokens, :integer
      add :cache_read_tokens, :integer
      add :cache_write_tokens, :integer
      add :reasoning_tokens, :integer
      add :total_cost, :float
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create index(:jidoka_inference_usage, [:inserted_at, :id])
  end
end
