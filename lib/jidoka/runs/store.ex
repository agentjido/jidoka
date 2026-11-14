defmodule Jidoka.Runs.Store do
  @moduledoc """
  Closed Ash boundary for product background runs.

  This store saves product identity and publication state. It never saves a
  Jido continuation or execution result checkpoint.
  """

  require Ash.Query

  alias Jidoka.Runs.{Approval, ApprovalRequest, BackgroundRun, Domain, Run}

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
    with {:ok, input} <- canonical_map(input),
         :ok <- validate(agent_id, workflow_kind, input, idempotency_key),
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

  @doc false
  @spec active_ids(String.t()) :: {:ok, [String.t()]} | {:error, term()}
  def active_ids(agent_id) when is_binary(agent_id) do
    BackgroundRun
    |> Ash.Query.filter(agent_id == ^agent_id and state not in ^@terminal_states)
    |> Ash.Query.sort(:id)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, runs} -> {:ok, Enum.map(runs, & &1.id)}
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def active_ids(_agent_id), do: {:error, :invalid_background_run}

  @doc false
  @spec destroy_for_agent(String.t()) :: :ok | {:error, term()}
  def destroy_for_agent(agent_id) when is_binary(agent_id) do
    result =
      Ash.transact([ApprovalRequest, BackgroundRun], fn ->
        query =
          BackgroundRun
          |> Ash.Query.filter(agent_id == ^agent_id)
          |> Ash.Query.sort(:id)

        with {:ok, runs} <- Ash.read(query, domain: Domain, authorize?: false),
             :ok <- destroy_runs(runs) do
          :ok
        end
      end)

    case result do
      {:ok, :ok} -> :ok
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def destroy_for_agent(_agent_id), do: {:error, :invalid_background_run}

  @doc "Creates or returns the exact approval request for one product run."
  @spec put_approval_request(Run.t()) :: {:ok, Approval.t()} | {:error, term()}
  def put_approval_request(%Run{workflow_kind: :agent_approval, input: input} = run) do
    attrs = %{
      prompt: Map.fetch!(input, "prompt"),
      details: Map.get(input, "details", %{})
    }

    case get_approval_record(run.id) do
      {:ok, nil} -> create_approval(run.id, attrs)
      {:ok, approval} -> exact_approval(approval, attrs)
      {:error, _reason} = error -> error
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def put_approval_request(_run), do: {:error, :background_run_approval_not_supported}

  @doc "Returns one saved approval request and decision."
  @spec get_approval(String.t()) :: {:ok, Approval.t()} | {:error, term()}
  def get_approval(run_id) when is_binary(run_id) do
    case get_approval_record(run_id) do
      {:ok, nil} -> {:error, :background_run_approval_not_found}
      {:ok, approval} -> {:ok, Approval.from_record(approval)}
      {:error, _reason} = error -> error
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def get_approval(_run_id), do: {:error, :background_run_approval_not_found}

  @doc "Saves one idempotent human decision before Jido receives its Signal."
  @spec decide_approval(String.t(), Approval.decision(), String.t(), map()) ::
          {:ok, Approval.t()} | {:error, term()}
  def decide_approval(run_id, decision, decision_key, decision_data)
      when is_binary(run_id) and decision in [:approved, :denied] and
             is_binary(decision_key) and is_map(decision_data) do
    with :ok <- valid_decision_key(decision_key),
         false <- is_struct(decision_data),
         {:ok, decision_data} <- canonical_map(decision_data),
         {:ok, approval} <- required_approval_record(run_id) do
      decide_approval_record(approval, decision, decision_key, decision_data)
    else
      true -> {:error, :invalid_background_run_decision}
      {:error, _reason} = error -> error
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def decide_approval(_run_id, _decision, _decision_key, _decision_data),
    do: {:error, :invalid_background_run_decision}

  @doc "Marks that Jido accepted the saved decision Signal."
  @spec approval_signalled(String.t()) :: {:ok, Approval.t()} | {:error, term()}
  def approval_signalled(run_id) when is_binary(run_id) do
    with {:ok, approval} <- required_approval_record(run_id) do
      case approval do
        %ApprovalRequest{state: :pending} ->
          {:error, :background_run_approval_not_decided}

        %ApprovalRequest{signalled_at: %DateTime{}} ->
          {:ok, Approval.from_record(approval)}

        %ApprovalRequest{} ->
          approval
          |> update_approval_record(%{signalled_at: DateTime.utc_now()})
          |> approval_result()
      end
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def approval_signalled(_run_id), do: {:error, :background_run_approval_not_found}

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

  defp validate(agent_id, workflow_kind, input, idempotency_key)
       when workflow_kind in [:agent_readiness, :agent_approval, :timer_delivery] do
    with :ok <- validate_common(agent_id, input, idempotency_key),
         do: validate_workflow_input(workflow_kind, input)
  end

  defp validate(_agent_id, _workflow_kind, _input, _idempotency_key),
    do: {:error, :unsupported_background_workflow}

  defp validate_common(agent_id, input, idempotency_key) do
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
        :ok
    end
  end

  defp validate_workflow_input(:agent_readiness, _input), do: :ok

  defp validate_workflow_input(:agent_approval, input) do
    prompt = Map.get(input, "prompt")
    details = Map.get(input, "details", %{})

    if is_binary(prompt) and String.trim(prompt) != "" and byte_size(prompt) <= 2_000 and
         is_map(details) and not is_struct(details),
       do: :ok,
       else: {:error, :invalid_background_run_approval}
  end

  defp validate_workflow_input(:timer_delivery, input) do
    expected_keys = ~w(delivery_key schedule_id scheduled_at signal timer_kind)

    valid? =
      Enum.sort(Map.keys(input)) == expected_keys and
        valid_timer_identity?(input["delivery_key"]) and
        valid_timer_identity?(input["schedule_id"]) and
        input["timer_kind"] in ["cron", "once"] and
        valid_scheduled_at?(input["scheduled_at"]) and
        valid_timer_signal?(input["signal"])

    if valid?, do: :ok, else: {:error, :invalid_timer_delivery}
  end

  defp valid_timer_identity?(value),
    do: is_binary(value) and byte_size(value) in 1..249

  defp valid_scheduled_at?(value) when is_binary(value) do
    match?({:ok, %DateTime{}, 0}, DateTime.from_iso8601(value))
  end

  defp valid_scheduled_at?(_value), do: false

  defp valid_timer_signal?(value) when is_map(value) and not is_struct(value),
    do: match?({:ok, %Jido.Signal{}}, Jido.Signal.Codec.from_map(value))

  defp valid_timer_signal?(_value), do: false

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

  defp create_approval(run_id, attrs) do
    ApprovalRequest
    |> Ash.Changeset.for_create(:create, Map.merge(attrs, %{run_id: run_id, state: :pending}))
    |> Ash.create(domain: Domain, authorize?: false)
    |> approval_result()
  end

  defp exact_approval(%ApprovalRequest{} = approval, attrs) do
    if approval.prompt == attrs.prompt and approval.details == attrs.details,
      do: {:ok, Approval.from_record(approval)},
      else: {:error, {:background_run_approval_conflict, approval.run_id}}
  end

  defp decide_approval_record(
         %ApprovalRequest{state: :decided} = approval,
         decision,
         decision_key,
         decision_data
       ) do
    if approval.decision == decision and approval.decision_key == decision_key and
         approval.decision_data == decision_data,
       do: {:ok, Approval.from_record(approval)},
       else: {:error, {:background_run_decision_conflict, approval.run_id}}
  end

  defp decide_approval_record(
         %ApprovalRequest{state: :pending} = approval,
         decision,
         decision_key,
         decision_data
       ) do
    with {:ok, owner} <- read_approval_by_decision_key(decision_key),
         :ok <- available_decision_key(owner, approval.run_id) do
      approval
      |> update_approval_record(%{
        state: :decided,
        decision_key: decision_key,
        decision: decision,
        decision_data: decision_data,
        decided_at: DateTime.utc_now()
      })
      |> approval_result()
    end
  end

  defp valid_decision_key(key) when byte_size(key) in 1..255, do: :ok
  defp valid_decision_key(_key), do: {:error, :invalid_background_run_decision}

  defp available_decision_key(nil, _run_id), do: :ok
  defp available_decision_key(%ApprovalRequest{run_id: run_id}, run_id), do: :ok

  defp available_decision_key(%ApprovalRequest{}, _run_id),
    do: {:error, :background_run_decision_key_conflict}

  defp read_approval_by_decision_key(decision_key) do
    ApprovalRequest
    |> Ash.Query.filter(decision_key == ^decision_key)
    |> Ash.read_one(domain: Domain, authorize?: false)
    |> case do
      {:ok, approval} -> {:ok, approval}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp get_approval_record(run_id) do
    case Ash.get(ApprovalRequest, run_id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, approval} -> {:ok, approval}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp required_approval_record(run_id) do
    case get_approval_record(run_id) do
      {:ok, nil} -> {:error, :background_run_approval_not_found}
      {:ok, approval} -> {:ok, approval}
      {:error, _reason} = error -> error
    end
  end

  defp update_approval_record(approval, attrs) do
    approval
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
  end

  defp approval_result({:ok, approval}), do: {:ok, Approval.from_record(approval)}
  defp approval_result({:error, _error}), do: {:error, @storage_error}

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

  defp destroy_runs(runs) do
    Enum.reduce_while(runs, :ok, fn run, :ok ->
      case Ash.destroy(run, domain: Domain, authorize?: false) do
        :ok -> {:cont, :ok}
        {:ok, _run} -> {:cont, :ok}
        {:error, _error} -> {:halt, {:error, @storage_error}}
      end
    end)
  end
end
