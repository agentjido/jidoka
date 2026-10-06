defmodule Jidoka.Agents.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Agents.Agent)
    resource(Jidoka.Agents.AgentEvent)
  end
end
