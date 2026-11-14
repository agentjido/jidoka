defmodule Jidoka.Runs do
  use Boundary,
    deps: [Jidoka.{Agents, Jido, Repo, Storage}],
    exports: [RecoveryCoordinator, Run]

  @moduledoc """
  Owns product background runs that execute through `Jido.Durable`.

  Jidoka stores product identity, state, and the published outcome. Jido owns
  the saved Flow continuation and execution result.
  """

  alias Jido.Durable
  alias Jido.Durable.Status
  alias Jidoka.Agents
  alias Jidoka.Runs.{AgentReadinessFlow, Run, Store}

  @default_jido Jidoka.Jido
  @terminal_states [:completed, :failed, :uncertain]
  @allowed_options [:jido, :now, :operation_timeout]

  @doc "Starts or returns one idempotent durable background run."
  @spec start(String.t(), Run.workflow_kind(), map(), String.t(), keyword()) ::
          {:ok, Run.t()} | {:error, term()}
  def start(agent_id, workflow_kind, input, idempotency_key, opts \\ [])

  def start(agent_id, workflow_kind, input, idempotency_key, opts)
      when is_binary(agent_id) and is_map(input) and is_binary(idempotency_key) and
             is_list(opts) do
    with :ok <- validate_options(opts) do
      result =
        Store.with_command(agent_id, idempotency_key, fn ->
          case Store.find(agent_id, idempotency_key) do
            {:ok, _existing} ->
              put_and_continue(agent_id, workflow_kind, input, idempotency_key, opts)

            {:error, :background_run_not_found} ->
              with :ok <- validate_agent(agent_id),
                   do: put_and_continue(agent_id, workflow_kind, input, idempotency_key, opts)

            {:error, _reason} = error ->
              error
          end
        end)

      wake_recovery(result)
      result
    end
  end

  def start(_agent_id, _workflow_kind, _input, _idempotency_key, _opts),
    do: {:error, :invalid_background_run}

  @doc "Returns one run and reconciles its current Jido execution state."
  @spec get(String.t(), keyword()) :: {:ok, Run.t()} | {:error, term()}
  def get(run_id, opts \\ [])

  def get(run_id, opts) when is_binary(run_id) and is_list(opts) do
    with :ok <- validate_options(opts) do
      Store.with_command(run_id, fn ->
        with {:ok, run} <- Store.get(run_id), do: reconcile(run, opts)
      end)
    end
  end

  def get(_run_id, _opts), do: {:error, :background_run_not_found}

  @doc "Returns one run by its product idempotency identity."
  @spec find(String.t(), String.t()) :: {:ok, Run.t()} | {:error, term()}
  def find(agent_id, idempotency_key), do: Store.find(agent_id, idempotency_key)

  @doc false
  @spec recover(String.t(), keyword()) :: {:ok, Run.t()} | {:error, term()}
  def recover(run_id, opts \\ []), do: get(run_id, opts)

  defp continue_start(%Run{state: state} = run, _opts) when state in @terminal_states,
    do: {:ok, run}

  defp continue_start(%Run{state: :pending} = run, opts) do
    with {:ok, signal} <- request_signal(run),
         {:ok, %Status{} = status} <-
           Durable.start(jido(opts), flow(run.workflow_kind), signal, start_options(run, opts)) do
      publish_status(run, status, opts, false)
    else
      {:error, _reason} -> {:error, {:background_run_deferred, run.id}}
    end
  end

  defp continue_start(%Run{} = run, opts), do: reconcile(run, opts)

  defp put_and_continue(agent_id, workflow_kind, input, idempotency_key, opts) do
    with {:ok, run} <- Store.put(agent_id, workflow_kind, input, idempotency_key),
         do: continue_start(run, opts)
  end

  defp reconcile(%Run{state: state} = run, _opts) when state in @terminal_states,
    do: {:ok, run}

  defp reconcile(%Run{} = run, opts) do
    with {:ok, ref} <- Durable.ref(jido(opts), run.jido_run_id),
         {:ok, %Status{} = status} <- Durable.status(jido(opts), ref) do
      publish_status(run, status, opts, true)
    else
      {:error, :not_found} when run.state == :pending -> continue_start(run, opts)
      {:error, _reason} -> {:error, {:background_run_deferred, run.id}}
    end
  end

  defp publish_status(run, %Status{state: :completed, ref: ref}, opts, _resume?) do
    case Durable.result(jido(opts), ref) do
      {:ok, outcome} when is_map(outcome) -> publish_outcome(run.id, outcome)
      {:ok, outcome, _effects} when is_map(outcome) -> publish_outcome(run.id, outcome)
      {:error, reason} -> Store.fail(run.id, :failed, failure(reason))
      _other -> Store.fail(run.id, :failed, %{"code" => "invalid_durable_result"})
    end
  end

  defp publish_status(run, %Status{state: state, ref: ref}, opts, _resume?)
       when state in [:failed, :uncertain] do
    reason =
      case Durable.result(jido(opts), ref) do
        {:error, error} -> error
        other -> other
      end

    Store.fail(run.id, state, failure(reason))
  end

  defp publish_status(run, %Status{state: :ready, ref: ref}, opts, true) do
    resume(run, ref, opts)
  end

  defp publish_status(run, %Status{state: :running}, _opts, _resume?) do
    Store.observe(run.id, :running, nil)
  end

  defp publish_status(
         run,
         %Status{state: :waiting, ref: ref, next_wake_at: next_wake_at},
         opts,
         true
       ) do
    if due?(next_wake_at, opts) do
      resume(run, ref, opts)
    else
      Store.observe(run.id, :waiting, next_wake_at)
    end
  end

  defp publish_status(run, %Status{state: :waiting, next_wake_at: next_wake_at}, _opts, false) do
    Store.observe(run.id, :waiting, next_wake_at)
  end

  defp resume(run, ref, opts) do
    case Durable.resume(jido(opts), ref, resume_options(opts)) do
      {:ok, %Status{} = status} -> publish_status(run, status, opts, false)
      {:error, _reason} -> {:error, {:background_run_deferred, run.id}}
    end
  end

  defp validate_agent(agent_id) do
    case Agents.agent_status(agent_id) do
      status when status in [:ready, :disabled, :pending] -> :ok
      :not_found -> {:error, :agent_not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  defp request_signal(%Run{} = run) do
    Jido.Signal.new(
      "jidoka.runs.agent_readiness.requested",
      %{agent_id: run.agent_id, request: run.input},
      id: run.jido_run_id,
      source: "/jidoka/runs",
      subject: run.agent_id
    )
  end

  defp flow(:agent_readiness), do: AgentReadinessFlow

  defp wake_recovery({:ok, %Run{state: state}}) when state not in @terminal_states do
    Jidoka.Runs.RecoveryCoordinator.wake()
  end

  defp wake_recovery(_result), do: :ok

  defp start_options(run, opts) do
    [id: run.jido_run_id]
    |> put_option(:operation_timeout, opts)
    |> put_option(:now, opts)
  end

  defp resume_options(opts) do
    []
    |> put_option(:operation_timeout, opts)
    |> put_option(:now, opts)
  end

  defp put_option(target, key, source) do
    case Keyword.fetch(source, key) do
      {:ok, value} -> Keyword.put(target, key, value)
      :error -> target
    end
  end

  defp jido(opts), do: Keyword.get(opts, :jido, @default_jido)

  defp due?(nil, _opts), do: false

  defp due?(deadline, opts),
    do: deadline <= Keyword.get(opts, :now, System.system_time(:millisecond))

  defp validate_options(opts) do
    cond do
      not Keyword.keyword?(opts) ->
        {:error, :invalid_background_run_options}

      Keyword.keys(opts) -- @allowed_options != [] ->
        {:error, :invalid_background_run_options}

      not is_atom(Keyword.get(opts, :jido, @default_jido)) ->
        {:error, :invalid_background_run_options}

      Keyword.has_key?(opts, :now) and
          not (is_integer(opts[:now]) and opts[:now] >= 0) ->
        {:error, :invalid_background_run_options}

      Keyword.has_key?(opts, :operation_timeout) and
          not valid_timeout?(opts[:operation_timeout]) ->
        {:error, :invalid_background_run_options}

      true ->
        :ok
    end
  end

  defp valid_timeout?(:infinity), do: true
  defp valid_timeout?(timeout), do: is_integer(timeout) and timeout >= 0

  defp publish_outcome(run_id, outcome) do
    with {:ok, json} <- Jason.encode(outcome),
         {:ok, decoded} when is_map(decoded) <- Jason.decode(json) do
      Store.complete(run_id, decoded)
    else
      _other -> Store.fail(run_id, :failed, %{"code" => "invalid_durable_result"})
    end
  end

  defp failure(reason) do
    %{
      "code" => "durable_execution_failed",
      "reason" => inspect(reason, limit: 20, printable_limit: 1_000)
    }
  end
end
