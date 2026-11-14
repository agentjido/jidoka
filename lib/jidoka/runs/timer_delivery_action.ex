defmodule Jidoka.Runs.TimerDeliveryAction do
  @moduledoc false

  use Jido.Action, name: "jidoka_timer_delivery"

  alias Jido.Signal.Codec
  alias Jidoka.Agents

  @impl true
  def run(%{agent_id: agent_id, delivery: delivery}, context) do
    with {:ok, signal} <- Codec.from_map(delivery["signal"]),
         {:ok, result} <-
           Agents.deliver(agent_id, signal, jido: Map.get(context, :jido, Jidoka.Jido)) do
      {:ok,
       %{
         "agent_id" => agent_id,
         "delivery_key" => delivery["delivery_key"],
         "result" => result,
         "schedule_id" => delivery["schedule_id"],
         "signal_id" => signal.id,
         "timer_kind" => delivery["timer_kind"]
       }}
    else
      {:error, reason} ->
        {:error,
         Jido.Error.execution_error("Timer delivery failed", %{
           agent_id: agent_id,
           delivery_key: delivery["delivery_key"],
           reason: reason
         })}
    end
  end
end
