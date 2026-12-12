defmodule Jidoka.Runtime.HeadlessTasks do
  @moduledoc false
  use Supervisor

  @doc "Starts the task supervisor and its local run status table."
  def start_link(_opts), do: Supervisor.start_link(__MODULE__, :ok)

  @impl true
  def init(:ok) do
    :ets.new(__MODULE__, [:named_table, :public, read_concurrency: true])
    Supervisor.init([{Task.Supervisor, name: __MODULE__}], strategy: :one_for_one)
  end

  @doc "Returns the latest local execution state for an Agent."
  def status(agent) do
    case :ets.lookup(__MODULE__, agent) do
      [{^agent, {:running, pid}}] -> if Process.alive?(pid), do: :running, else: :failed
      [{^agent, status}] -> status
      [] -> :idle
    end
  rescue
    ArgumentError -> :idle
  end

  @doc "Tracks the run through delivery and records a failure if the callback raises."
  def track(agent, run) do
    put_status(agent, {:running, self()})
    result = run.()
    put_status(agent, outcome_status(result))
    result
  catch
    kind, reason ->
      put_status(agent, :failed)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  defp put_status(agent, status) do
    :ets.insert(__MODULE__, {agent, status})
  rescue
    ArgumentError -> :ok
  end

  defp outcome_status({:ok, %{"status" => "completed"}}), do: :ready
  defp outcome_status(_result), do: :failed
end
