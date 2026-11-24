defmodule JidokaTest.Load.ActionAgent do
  @moduledoc false

  use Jido.Agent, name: "load_action"

  alias Jido.Joi
  alias JidokaTest.Load.ReplyAction

  state do
    schema(Joi.object(%{completed: Joi.integer() |> Joi.default(0)}))
  end

  routes do
    signal_source("/load/action")

    route "load.action.request", ReplyAction do
      state(from: output(:state))
      reply("load.action.response", from: output())
    end
  end
end
