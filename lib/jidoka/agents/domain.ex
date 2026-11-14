defmodule Jidoka.Agents.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource Jidoka.Agents.Agent
    resource Jidoka.Agents.AgentDeletion
    resource Jidoka.Agents.AgentEvent
    resource Jidoka.Agents.AgentOperation
    resource Jidoka.Agents.AgentProvisioning
    resource Jidoka.Agents.Schedule
  end
end
