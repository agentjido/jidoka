defmodule JidokaTest.Agents.ServiceFlow do
  @moduledoc false

  use Jido.Flow, name: "await_service", schema: Jido.Joi.object(%{input: Jido.Joi.string()})

  flow do
    await "service", event: "service.response"
    timer "expiry", after_ms: 3_600_000
    output %{output: "finished"}
  end
end
