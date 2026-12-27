defmodule Jidoka.Repo.Postgres.Migrations.AddInferenceConnectionToUsage do
  use Ecto.Migration

  def up do
    alter table(:jidoka_inference_usage) do
      add :connection_id, :text
      add :connection_version, :integer
    end
  end

  def down do
    alter table(:jidoka_inference_usage) do
      remove :connection_version
      remove :connection_id
    end
  end
end
