defmodule Jidoka.Runs.TimerDeliveryFlow do
  @moduledoc "Delivers one saved Timer occurrence through a durable product run."

  use Jido.Flow, name: "jidoka_timer_delivery"

  alias Jidoka.Runs.TimerDeliveryAction

  flow do
    step "deliver",
      action: TimerDeliveryAction,
      params: %{agent_id: input(:agent_id), delivery: input(:delivery)}

    output result("deliver")
  end
end
