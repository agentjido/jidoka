defmodule JidokaTest.AshData do
  @moduledoc false

  alias Jidoka.Agents.{Agent, AgentEvent, AgentOperation, AgentProvisioning, Domain}

  def agent(id) do
    Ash.get!(Agent, id, domain: Domain, authorize?: false, not_found_error?: false)
  end

  def agents do
    Agent
    |> Ash.Query.sort(:id)
    |> Ash.read!(domain: Domain, authorize?: false)
  end

  def events do
    AgentEvent
    |> Ash.Query.sort([:subject_id, :subject_version, :id])
    |> Ash.read!(domain: Domain, authorize?: false)
  end

  def count(resource) when resource in [Agent, AgentEvent, AgentOperation, AgentProvisioning] do
    Ash.count!(resource, domain: Domain, authorize?: false)
  end

  def delete_agents! do
    agents = agents()
    Enum.each(agents, &Ash.destroy!(&1, domain: Domain, authorize?: false))
    length(agents)
  end

  def create_event!(attrs) do
    AgentEvent
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create!(domain: Domain, authorize?: false)
  end
end
