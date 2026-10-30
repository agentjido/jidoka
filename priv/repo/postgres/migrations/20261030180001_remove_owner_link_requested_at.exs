defmodule Jidoka.Repo.Postgres.Migrations.RemoveOwnerLinkRequestedAt do
  @moduledoc false

  use Ecto.Migration

  def up do
    alter table(:jidoka_onboarding_states) do
      remove(:owner_link_requested_at)
    end
  end

  def down do
    alter table(:jidoka_onboarding_states) do
      add(:owner_link_requested_at, :utc_datetime_usec)
    end
  end
end
