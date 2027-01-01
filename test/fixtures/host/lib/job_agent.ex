defmodule Pickle.JobAgent do
  @moduledoc false

  use Jido.Agent, name: "job", plugins: [Jido.Plugin.FSM]
  import AshJido.State, only: [ash: 2]

  state do
    ash(Pickle.Job, fsm: :state)
  end

  state_machine do
    initial :queued
    transition :run, from: :queued, route: :run, to: :done
    transition :reset, from: :done, route: :reset, to: :queued
  end

  routes do
    signal_source "/pickle"

    route "job.run", Pickle.JobResult, as: :run, defaults: %{result: "done"} do
      state(:unchanged)
      reply("job.result", from: output())
    end

    route "job.reset", Pickle.JobResult, as: :reset, defaults: %{result: "queued"} do
      state(:unchanged)
      reply("job.result", from: output())
    end
  end
end
