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

  @doc """
  Runs the work under this supervisor, so that it continues when the caller
  leaves, and waits for the result for at most `wait` milliseconds.
  """
  def bounded(work, :infinity), do: {:done, work.()}

  def bounded(work, wait) when is_integer(wait) and wait >= 0 do
    reply = :erlang.alias([:reply])

    case start(fn -> send(reply, {reply, work.()}) end) do
      :started ->
        receive do
          {^reply, result} -> {:done, result}
        after
          wait ->
            # A reply sent after this point is dropped.
            :erlang.unalias(reply)

            receive do
              {^reply, result} -> {:done, result}
            after
              0 -> :pending
            end
        end

      :unavailable ->
        :erlang.unalias(reply)
        {:done, work.()}
    end
  end

  # Without the supervisor, the caller runs the work itself, once.
  defp start(task) do
    case Task.Supervisor.start_child(__MODULE__, task) do
      {:ok, _pid} -> :started
      _not_started -> :unavailable
    end
  catch
    :exit, _reason -> :unavailable
  end

  defp put_status(agent, status) do
    :ets.insert(__MODULE__, {agent, status})
  rescue
    ArgumentError -> :ok
  end

  defp outcome_status({:ok, %{"status" => "completed"}}), do: :ready
  defp outcome_status(_result), do: :failed
end
