defmodule JidokaTest.Agents.ReviewAgent do
  @moduledoc false

  use Jido.Agent, name: "review_agent"

  state do
    schema Jido.Joi.object(%{count: Jido.Joi.integer() |> Jido.Joi.default(0)})
  end

  routes do
    signal_source("/fixture/review")

    route "review.start", JidokaTest.Agents.ReviewFlow do
      state(from: output(:state))
      reply("review.finished", from: output(:reply))
    end

    route "service.start", JidokaTest.Agents.ServiceFlow do
      state(:unchanged)
      reply("service.finished", from: output())
    end
  end
end
