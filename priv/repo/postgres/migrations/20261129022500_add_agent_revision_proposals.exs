defmodule Jidoka.Repo.Postgres.Migrations.AddAgentRevisionProposals do
  use Ecto.Migration

  def change do
    alter table(:jidoka_agent_drafts) do
      add :proposal, :map
    end
  end
end
