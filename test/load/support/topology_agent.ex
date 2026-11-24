defmodule JidokaTest.Load.TopologyAgent do
  @moduledoc false

  use Jido.Agent, name: "load_topology"

  alias Jido.Joi
  alias JidokaTest.Load.{ActionAgent, ReplyAction}

  state do
    schema(Joi.object(%{completed: Joi.integer() |> Joi.default(0)}))
  end

  routes do
    signal_source("/load/topology")

    route "load.action.request", ReplyAction do
      state(from: output(:state))
      reply("load.action.response", from: output())
    end
  end

  topology do
    agent :workers, ActionAgent do
      count(3)
    end
  end
end
