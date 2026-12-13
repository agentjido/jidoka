defmodule Jidoka.Repo.Postgres.Migrations.AddInferenceConnectionToUsage do
  use Ecto.Migration

  def change do
    alter table(:jidoka_inference_usage) do
      add :connection_id, :text
      add :connection_version, :integer
    end
  end
end
