defmodule Jidoka.Repo.Postgres.Migrations.AddUserOnboardingState do
  @moduledoc false

  use Ecto.Migration

  def change do
    alter table(:jidoka_users) do
      add(:onboarding_completed_at, :utc_datetime_usec)
    end
  end
end
