defmodule Jidoka.Repo.Postgres.Migrations.AddLocalDeviceOnboarding do
  @moduledoc false

  use Ecto.Migration

  def up do
    alter table(:jidoka_users) do
      add(:name, :varchar, size: 200)
    end

    alter table(:jidoka_onboarding_states) do
      add(:connection_confirmed_at, :utc_datetime_usec)
      add(:owner_name, :varchar, size: 200)
      add(:owner_email, :citext)
      add(:owner_link_requested_at, :utc_datetime_usec)
    end
  end

  def down do
    alter table(:jidoka_onboarding_states) do
      remove(:owner_link_requested_at)
      remove(:owner_email)
      remove(:owner_name)
      remove(:connection_confirmed_at)
    end

    alter table(:jidoka_users) do
      remove(:name)
    end
  end
end
