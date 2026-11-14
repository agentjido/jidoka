defmodule Jidoka.Runs.Store do
  @moduledoc """
  Closed Ash boundary for product background runs.

  This store saves product identity and publication state. It never saves a
  Jido continuation or execution result checkpoint.
  """

  require Ash.Query

  alias Jidoka.Runs.{BackgroundRun, Domain, Run}

  @storage_error :background_run_storage_error
  @terminal_states [:completed, :failed, :uncertain]

  @doc false
  @spec with_command(String.t(), String.t(), (-> result)) :: result when result: term()
  def with_command(agent_id, idempotency_key, operation)
      when is_binary(agent_id) and is_binary(idempotency_key) and is_function(operation, 0) do
    :global.trans({{__MODULE__, :command, agent_id, idempotency_key}, self()}, operation)
  end

  def with_command(_agent_id, _idempotency_key, _operation),
    do: {:error, :invalid_background_run}

  @doc false
  @spec with_command(String.t(), (-> result)) :: result when result: term()
  def with_command(run_id, operation) when is_binary(run_id) and is_function(operation, 0) do
    :global.trans({{__MODULE__, :command, run_id}, self()}, operation)
  end

  def with_command(_run_id, _operation), do: {:error, :background_run_not_found}

  @doc "Creates or returns one exact product run."
  @spec put(String.t(), Run.workflow_kind(), map(), String.t()) ::
          {:ok, Run.t()} | {:error, term()}
  def put(agent_id, workflow_kind, input, idempotency_key)
      when is_binary(agent_id) and is_map(input) and is_binary(idempotency_key) do
    with :ok <- validate(agent_id, workflow_kind, input, idempotency_key),
         {:ok, input} <- canonical_map(input),
         {:ok, existing} <- read_by_key(agent_id, idempotency_key) do
      case existing do
        nil -> create(agent_id, workflow_kind, input, idempotency_key)
        %BackgroundRun{} = run -> exact(run, workflow_kind, input)
      end
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def put(_agent_id, _workflow_kind, _input, _idempotency_key),
    do: {:error, :invalid_background_run}

  @doc "Returns one product run."
  @spec get(String.t()) :: {:ok, Run.t()} | {:error, term()}
  def get(run_id) when is_binary(run_id) do
    case Ash.get(BackgroundRun, run_id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} -> {:error, :background_run_not_found}
      {:ok, run} -> {:ok, Run.from_record(run)}
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def get(_run_id), do: {:error, :background_run_not_found}

  @doc "Returns one run by its product idempotency identity."
  @spec find(String.t(), String.t()) :: {:ok, Run.t()} | {:error, term()}
  def find(agent_id, idempotency_key)
      when is_binary(agent_id) and is_binary(idempotency_key) do
    case read_by_key(agent_id, idempotency_key) do
      {:ok, nil} -> {:error, :background_run_not_found}
      {:ok, run} -> {:ok, Run.from_record(run)}
      {:error, _reason} = error -> error
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def find(_agent_id, _idempotency_key), do: {:error, :background_run_not_found}

  @doc "Records the latest nonterminal Jido execution state."
  @spec observe(String.t(), :running | :waiting, non_neg_integer() | nil) ::
          {:ok, Run.t()} | {:error, term()}
  def observe(run_id, state, next_wake_at_ms)
      when is_binary(run_id) and state in [:running, :waiting] and
             (is_nil(next_wake_at_ms) or
                (is_integer(next_wake_at_ms) and next_wake_at_ms >= 0)) do
    update(run_id, fn
      %BackgroundRun{state: state} = run when state in @terminal_states ->
        {:ok, run}

      %BackgroundRun{} = run ->
        update_record(run, %{state: state, next_wake_at_ms: next_wake_at_ms})
    end)
  end

  def observe(_run_id, _state, _next_wake_at_ms), do: {:error, :invalid_background_run_state}

  @doc "Publishes one normal product outcome."
  @spec complete(String.t(), map()) :: {:ok, Run.t()} | {:error, term()}
  def complete(run_id, outcome) when is_binary(run_id) and is_map(outcome) do
    update(run_id, fn
      %BackgroundRun{state: :completed, outcome: ^outcome} = run ->
        {:ok, run}

      %BackgroundRun{state: :completed} ->
        {:error, {:background_run_publication_conflict, run_id}}

      %BackgroundRun{state: state} when state in [:failed, :uncertain] ->
        {:error, {:background_run_terminal_conflict, run_id}}

      %BackgroundRun{} = run ->
        update_record(run, %{
          state: :completed,
          next_wake_at_ms: nil,
          outcome: outcome,
          failure: nil,
          published_at: DateTime.utc_now()
        })
    end)
  end

  def complete(_run_id, _outcome), do: {:error, :invalid_background_run_outcome}

  @doc "Publishes one failed or uncertain product outcome."
  @spec fail(String.t(), :failed | :uncertain, map()) :: {:ok, Run.t()} | {:error, term()}
  def fail(run_id, state, failure)
      when is_binary(run_id) and state in [:failed, :uncertain] and is_map(failure) do
    update(run_id, fn
      %BackgroundRun{state: ^state, failure: ^failure} = run ->
        {:ok, run}

      %BackgroundRun{state: terminal} when terminal in @terminal_states ->
        {:error, {:background_run_terminal_conflict, run_id}}

      %BackgroundRun{} = run ->
        update_record(run, %{
          state: state,
          next_wake_at_ms: nil,
          outcome: nil,
          failure: failure,
          published_at: DateTime.utc_now()
        })
    end)
  end

  def fail(_run_id, _state, _failure), do: {:error, :invalid_background_run_failure}

  @doc "Lists one bounded recovery batch."
  @spec incomplete(pos_integer()) :: {:ok, [Run.t()]} | {:error, term()}
  def incomplete(limit) when is_integer(limit) and limit > 0 do
    BackgroundRun
    |> Ash.Query.filter(state == :pending or state == :running or state == :waiting)
    |> Ash.Query.sort([:inserted_at, :id])
    |> Ash.Query.limit(limit)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, runs} -> {:ok, Enum.map(runs, &Run.from_record/1)}
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def incomplete(_limit), do: {:error, :invalid_background_run_query}

  defp validate(agent_id, :agent_readiness, input, idempotency_key) do
    cond do
      not Regex.match?(~r/^[a-z][a-z0-9_-]*$/, agent_id) ->
        {:error, :invalid_background_run}

      byte_size(agent_id) > 64 ->
        {:error, :invalid_background_run}

      byte_size(idempotency_key) not in 1..255 ->
        {:error, :invalid_background_run}

      is_struct(input) ->
        {:error, :invalid_background_run}

      true ->
        case canonical_map(input) do
          {:ok, _input} -> :ok
          {:error, _reason} -> {:error, :invalid_background_run}
        end
    end
  end

  defp validate(_agent_id, _workflow_kind, _input, _idempotency_key),
    do: {:error, :unsupported_background_workflow}

  defp canonical_map(value) do
    with {:ok, json} <- Jason.encode(value),
         {:ok, decoded} when is_map(decoded) <- Jason.decode(json) do
      {:ok, decoded}
    else
      _other -> {:error, :invalid_background_run}
    end
  end

  defp create(agent_id, workflow_kind, input, idempotency_key) do
    id = Ecto.UUID.generate()

    BackgroundRun
    |> Ash.Changeset.for_create(:create, %{
      id: id,
      agent_id: agent_id,
      idempotency_key: idempotency_key,
      workflow_kind: workflow_kind,
      input: input,
      state: :pending,
      jido_run_id: id
    })
    |> Ash.create(domain: Domain, authorize?: false)
    |> case do
      {:ok, run} -> {:ok, Run.from_record(run)}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp exact(%BackgroundRun{} = run, workflow_kind, input) do
    if run.workflow_kind == workflow_kind and run.input == input,
      do: {:ok, Run.from_record(run)},
      else: {:error, {:background_run_idempotency_conflict, run.id}}
  end

  defp read_by_key(agent_id, idempotency_key) do
    BackgroundRun
    |> Ash.Query.filter(agent_id == ^agent_id and idempotency_key == ^idempotency_key)
    |> Ash.read_one(domain: Domain, authorize?: false)
    |> case do
      {:ok, run} -> {:ok, run}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp update(run_id, operation) do
    with {:ok, run} <- get_record(run_id),
         {:ok, updated} <- operation.(run) do
      {:ok, Run.from_record(updated)}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  defp get_record(run_id) do
    case Ash.get(BackgroundRun, run_id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} -> {:error, :background_run_not_found}
      {:ok, run} -> {:ok, run}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp update_record(run, attrs) do
    run
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
    |> case do
      {:ok, updated} -> {:ok, updated}
      {:error, _error} -> {:error, @storage_error}
    end
  end
end
