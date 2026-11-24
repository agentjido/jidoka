defmodule Jidoka.Repo.Postgres.Migrations.RemoveBackgroundRuns do
  use Ecto.Migration

  def up do
    drop_if_exists table(:jidoka_run_approvals)
    drop_if_exists table(:jidoka_background_runs)
  end

  # The retired tables are absent from the packaged migration history.
  def down, do: :ok
end
