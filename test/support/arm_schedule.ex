defmodule JidokaTest.Actions.ArmSchedule do
  @moduledoc false

  use Jido.Action,
    name: "arm_schedule",
    description: "Arm one recurring test schedule.",
    schema:
      Zoi.object(%{
        generation: Zoi.integer() |> Zoi.min(0),
        amount: Zoi.integer()
      })

  alias Jido.Plugin.Scheduler
  alias Jido.Signal

  def workbench_testable?, do: true

  def state_requirements do
    %{
      "reads" => %{},
      "writes" => %{},
      "write_refinements" => %{}
    }
  end

  @impl true
  def run(%{generation: generation, amount: amount}, context) do
    signal =
      Signal.new!("counter.increment", %{"amount" => amount}, source: "/tests/scheduler")

    directive =
      Scheduler.cron("tick", "* * * * * * *", signal,
        timezone: "Etc/UTC",
        generation: generation
      )

    {:ok, context.agent_state, [directive]}
  end
end
