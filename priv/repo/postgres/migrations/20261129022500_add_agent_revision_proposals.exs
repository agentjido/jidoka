defmodule Jidoka.Repo.Postgres.Migrations.AddAgentRevisionProposals do
  use Ecto.Migration

  def up do
    alter table(:jidoka_agent_drafts) do
      add :proposal, :map
    end
  end

  def down do
    alter table(:jidoka_agent_drafts) do
      remove :proposal
    end
  end
end
