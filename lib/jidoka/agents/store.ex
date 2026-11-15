defmodule Jidoka.Agents.Store do
  @moduledoc """
  Closed persistence boundary for Agent definitions and atomic archive cleanup.

  Ash Resources, Ash errors, Repos, and adapter details must not leave this
  module or its backend modules.
  """

  require Ash.Query

  alias Jidoka.Agents.{
    Agent,
    AgentDeletion,
    AgentEvent,
    AgentOperation,
    AgentProvisioning,
    Deletion,
    DerivedAgent,
    Domain,
    Operation,
    Replay,
    Schedule
  }

  alias Jidoka.Agents.StoredAgent
  alias Jidoka.Agents.Store.EventCodec

  @storage Application.compile_env!(:jidoka, :storage)
  @backend if(@storage.target == :server,
             do: Jidoka.Agents.Store.Postgres,
             else: Jidoka.Agents.Store.Sqlite
           )
  @resources [AgentDeletion, AgentEvent, Agent, AgentOperation, AgentProvisioning, Schedule]
  @subject_type AgentEvent.subject_type()
  @created AgentEvent.created_type()
  @revised AgentEvent.revised_type()
  @enabled AgentEvent.enabled_type()
  @disabled AgentEvent.disabled_type()
  @archived AgentEvent.archived_type()
  @activation_changed AgentEvent.activation_changed_type()
  @definition_prepared AgentEvent.definition_prepared_type()
  @event_version AgentEvent.event_version()
  @storage_error :agent_storage_error
  @transaction_error_key {__MODULE__, :transaction_error}

  @doc "Returns one stored Agent."
  @spec get(String.t()) ::
          {:ok, StoredAgent.t()} | {:error, :agent_not_found | :agent_storage_error}
  def get(id) when is_binary(id) do
    if valid_id?(id) do
      case deletion(id) do
        {:ok, %Deletion{state: :completed}} -> {:error, :agent_deleted}
        {:ok, %Deletion{}} -> {:error, :agent_deleting}
        {:error, :agent_deletion_not_found} -> get_agent(id)
        {:error, _reason} -> {:error, @storage_error}
      end
    else
      {:error, :agent_not_found}
    end
  end

  def get(_id), do: {:error, :agent_not_found}

  @doc "Lists all stored Agents in identity order."
  @spec list() :: {:ok, [StoredAgent.t()]} | {:error, :agent_storage_error}
  def list do
    with {:ok, deleted_ids} <- deletion_ids(),
         {:ok, agents} <-
           Agent
           |> Ash.Query.sort(:id)
           |> read_agents() do
      {:ok, Enum.reject(agents, &MapSet.member?(deleted_ids, &1.id))}
    end
  end

  @doc "Returns saved permanent deletion progress or its completed tombstone."
  @spec deletion(String.t()) ::
          {:ok, Deletion.t()} | {:error, :agent_deletion_not_found | :agent_storage_error}
  def deletion(id) when is_binary(id) do
    if valid_id?(id) do
      case Ash.get(AgentDeletion, id,
             domain: Domain,
             authorize?: false,
             not_found_error?: false
           ) do
        {:ok, nil} -> {:error, :agent_deletion_not_found}
        {:ok, record} -> {:ok, Deletion.from_record(record)}
        {:error, _error} -> {:error, @storage_error}
      end
    else
      {:error, :agent_deletion_not_found}
    end
  end

  def deletion(_id), do: {:error, :agent_deletion_not_found}

  @doc false
  @spec get_for_deletion(String.t()) :: {:ok, StoredAgent.t()} | {:error, term()}
  def get_for_deletion(id) when is_binary(id), do: get_agent(id)

  def get_for_deletion(_id), do: {:error, :agent_not_found}

  @doc "Starts deletion and atomically makes stored runtime intent inactive."
  @spec begin_deletion(String.t()) :: {:ok, Deletion.t()} | {:error, term()}
  def begin_deletion(id) when is_binary(id) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           {:ok, deletion} <- read_deletion_for_update(id) do
        case deletion do
          %AgentDeletion{} = existing ->
            existing

          nil ->
            with {:ok, agent} <- read_for_update(id),
                 :ok <- provisioning_ready(id),
                 {:ok, disabled} <- disable_for_deletion(agent),
                 {:ok, created} <- create_deletion(disabled) do
              created
            end
        end
      end
    end)
    |> deletion_result()
  end

  def begin_deletion(_id), do: {:error, :agent_not_found}

  @doc false
  @spec mark_deletion_inactive(String.t()) :: {:ok, Deletion.t()} | {:error, term()}
  def mark_deletion_inactive(id), do: advance_deletion(id, :blocking, :inactive, %{})

  @doc false
  @spec mark_runtime_deleted(String.t()) :: {:ok, Deletion.t()} | {:error, term()}
  def mark_runtime_deleted(id) do
    advance_deletion(id, :inactive, :runtime_deleted, %{runtime_deleted_at: DateTime.utc_now()})
  end

  @doc "Returns active product operations that prevent permanent deletion."
  @spec active_operation_ids(String.t()) :: {:ok, [String.t()]} | {:error, term()}
  def active_operation_ids(agent_id) when is_binary(agent_id) do
    AgentOperation
    |> Ash.Query.filter(agent_id == ^agent_id and state in [:pending, :submitted])
    |> Ash.Query.sort(:id)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, operations} -> {:ok, Enum.map(operations, & &1.id)}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  def active_operation_ids(_agent_id), do: {:error, :agent_not_found}

  @doc "Deletes Agent-owned product records and completes the retained tombstone."
  @spec complete_deletion(String.t()) :: {:ok, Deletion.t()} | {:error, term()}
  def complete_deletion(id) when is_binary(id) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           {:ok, %AgentDeletion{} = deletion} <- required_deletion_for_update(id) do
        case deletion.state do
          :completed ->
            deletion

          :runtime_deleted ->
            with :ok <- destroy_agent_records(AgentOperation, agent_id: id),
                 :ok <- destroy_agent_records(Schedule, agent_id: id),
                 :ok <- destroy_agent_provisioning(id),
                 :ok <-
                   destroy_agent_records(AgentEvent, subject_type: @subject_type, subject_id: id),
                 :ok <- destroy_agent_projection(id),
                 {:ok, completed} <-
                   update_deletion(deletion, %{state: :completed, deleted_at: DateTime.utc_now()}) do
              completed
            end

          _state ->
            halt(:agent_runtime_deletion_not_confirmed)
        end
      end
    end)
    |> deletion_result()
  end

  def complete_deletion(_id), do: {:error, :agent_not_found}

  @doc "Lists enabled stored Agents in identity order."
  @spec enabled() :: {:ok, [StoredAgent.t()]} | {:error, :agent_storage_error}
  def enabled do
    with {:ok, agents} <-
           Agent
           |> Ash.Query.filter(enabled: true)
           |> Ash.Query.sort(:id)
           |> read_agents() do
      {:ok, Enum.filter(agents, &(&1.provisioning_status == :ready))}
    end
  end

  @doc "Returns the accepted definition history for one Agent."
  @spec definition_history(String.t()) :: {:ok, [map()]} | {:error, term()}
  def definition_history(id) when is_binary(id) do
    if valid_id?(id) do
      case read_definition_events(id) do
        {:ok, []} ->
          {:error, :agent_not_found}

        {:ok, events} ->
          EventCodec.definition_history(events)

        {:error, _error} ->
          {:error, @storage_error}
      end
    else
      {:error, :agent_not_found}
    end
  end

  def definition_history(_id), do: {:error, :agent_not_found}

  @doc "Returns the complete durable event history for one Agent."
  @spec event_history(String.t()) :: {:ok, [map()]} | {:error, term()}
  def event_history(id) when is_binary(id) do
    if valid_id?(id) do
      case read_agent_events(id) do
        {:ok, []} ->
          {:error, :agent_not_found}

        {:ok, events} ->
          {:ok, Enum.map(events, &EventCodec.public_value/1)}

        {:error, _error} ->
          {:error, @storage_error}
      end
    else
      {:error, :agent_not_found}
    end
  end

  def event_history(_id), do: {:error, :agent_not_found}

  @doc false
  @spec with_definition_command(String.t(), keyword(), (-> result)) :: result when result: term()
  def with_definition_command(id, opts, operation)
      when is_binary(id) and is_list(opts) and is_function(operation, 0) do
    if valid_id?(id) do
      :global.trans({{__MODULE__, :definition_command, id}, self()}, operation)
    else
      {:error, :agent_not_found}
    end
  end

  def with_definition_command(_id, _opts, _operation), do: {:error, @storage_error}

  @doc false
  @spec with_provisioning_command(String.t(), (-> result)) :: result when result: term()
  def with_provisioning_command(id, operation) when is_binary(id) and is_function(operation, 0) do
    if valid_id?(id) do
      :global.trans({{__MODULE__, :provisioning_command, id}, self()}, operation)
    else
      {:error, :agent_not_found}
    end
  end

  def with_provisioning_command(_id, _operation), do: {:error, @storage_error}

  @doc false
  @spec with_operation_command(String.t(), String.t(), (-> result)) :: result
        when result: term()
  def with_operation_command(agent_id, key, operation)
      when is_binary(agent_id) and is_binary(key) and is_function(operation, 0) do
    if valid_id?(agent_id) and valid_idempotency_key?(key) do
      :global.trans({{__MODULE__, :operation_command, agent_id, key}, self()}, operation)
    else
      {:error, :invalid_agent_operation}
    end
  end

  def with_operation_command(_agent_id, _key, _operation),
    do: {:error, :invalid_agent_operation}

  @doc false
  @spec with_operation_command(String.t(), (-> result)) :: result when result: term()
  def with_operation_command(operation_id, operation)
      when is_binary(operation_id) and is_function(operation, 0) do
    if Ecto.UUID.cast(operation_id) == {:ok, operation_id} do
      :global.trans({{__MODULE__, :operation_command, operation_id}, self()}, operation)
    else
      {:error, :agent_operation_not_found}
    end
  end

  def with_operation_command(_operation_id, _operation),
    do: {:error, :agent_operation_not_found}

  @doc "Creates or returns one exact idempotent Agent operation."
  @spec put_operation(String.t(), String.t(), map()) ::
          {:ok, Operation.t()} | {:error, term()}
  def put_operation(agent_id, idempotency_key, signal)
      when is_binary(agent_id) and is_binary(idempotency_key) and is_map(signal) do
    with :ok <- valid_operation_input(agent_id, idempotency_key, signal) do
      case read_operation_by_key(agent_id, idempotency_key) do
        {:ok, nil} -> create_operation(agent_id, idempotency_key, signal)
        {:ok, operation} -> exact_operation(operation, signal)
        {:error, _reason} = error -> error
      end
    end
  end

  def put_operation(_agent_id, _idempotency_key, _signal),
    do: {:error, :invalid_agent_operation}

  @doc "Returns one Agent operation without exposing its Ash record."
  @spec get_operation(String.t()) ::
          {:ok, Operation.t()} | {:error, :agent_operation_not_found | :agent_storage_error}
  def get_operation(operation_id) when is_binary(operation_id) do
    if Ecto.UUID.cast(operation_id) == {:ok, operation_id} do
      case Ash.get(AgentOperation, operation_id,
             domain: Domain,
             authorize?: false,
             not_found_error?: false
           ) do
        {:ok, nil} -> {:error, :agent_operation_not_found}
        {:ok, operation} -> {:ok, Operation.from_record(operation)}
        {:error, _error} -> {:error, @storage_error}
      end
    else
      {:error, :agent_operation_not_found}
    end
  end

  def get_operation(_operation_id), do: {:error, :agent_operation_not_found}

  @doc "Returns one Agent operation by its product idempotency identity."
  @spec find_operation(String.t(), String.t()) ::
          {:ok, Operation.t()} | {:error, :agent_operation_not_found | :agent_storage_error}
  def find_operation(agent_id, idempotency_key)
      when is_binary(agent_id) and is_binary(idempotency_key) do
    if valid_id?(agent_id) and valid_idempotency_key?(idempotency_key) do
      case read_operation_by_key(agent_id, idempotency_key) do
        {:ok, nil} -> {:error, :agent_operation_not_found}
        {:ok, operation} -> {:ok, Operation.from_record(operation)}
        {:error, _reason} = error -> error
      end
    else
      {:error, :agent_operation_not_found}
    end
  end

  def find_operation(_agent_id, _idempotency_key),
    do: {:error, :agent_operation_not_found}

  @doc "Records that Jido accepted one stored operation."
  @spec operation_submitted(String.t()) :: {:ok, Operation.t()} | {:error, term()}
  def operation_submitted(operation_id) when is_binary(operation_id) do
    update_operation(operation_id, fn
      %AgentOperation{state: :pending} = operation ->
        update_operation_record(operation, %{state: :submitted})

      %AgentOperation{} = operation ->
        {:ok, operation}
    end)
  end

  def operation_submitted(_operation_id), do: {:error, :agent_operation_not_found}

  @doc "Stores one exact terminal Jido result for an Agent operation."
  @spec complete_operation(String.t(), map()) :: {:ok, Operation.t()} | {:error, term()}
  def complete_operation(
        operation_id,
        %{"turn_id" => operation_id, "status" => status} = result
      )
      when is_binary(operation_id) and status in ~w(committed failed cancelled timed_out) do
    update_operation(operation_id, fn
      %AgentOperation{state: state, result: stored} = operation
      when state in [:terminal, :acknowledged] ->
        if stored == result,
          do: {:ok, operation},
          else: halt({:agent_operation_result_conflict, operation_id})

      %AgentOperation{} = operation ->
        update_operation_record(operation, %{
          state: :terminal,
          result_status: String.to_existing_atom(status),
          result: result,
          completed_at_ms: result["completed_at_ms"]
        })
    end)
  end

  def complete_operation(_operation_id, _result), do: {:error, :invalid_agent_operation_result}

  @doc "Marks one terminal Agent operation as acknowledged."
  @spec acknowledge_operation(String.t()) :: {:ok, Operation.t()} | {:error, term()}
  def acknowledge_operation(operation_id) when is_binary(operation_id) do
    update_operation(operation_id, fn
      %AgentOperation{state: :acknowledged} = operation ->
        {:ok, operation}

      %AgentOperation{state: :terminal} = operation ->
        update_operation_record(operation, %{
          state: :acknowledged,
          acknowledged_at: DateTime.utc_now()
        })

      %AgentOperation{} ->
        halt(:agent_operation_not_terminal)
    end)
  end

  def acknowledge_operation(_operation_id), do: {:error, :agent_operation_not_found}

  defp read_agents(query) do
    query
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, resources} -> stored_agents(resources)
      {:error, _error} -> {:error, @storage_error}
    end
  end

  @doc "Appends an Agent created event and creates its disabled projection."
  @spec create(DerivedAgent.t(), keyword()) :: {:ok, StoredAgent.t()} | {:error, term()}
  def create(agent, opts \\ [])

  def create(%DerivedAgent{} = agent, opts) when is_list(opts) do
    with :ok <- valid_new_derived_agent(agent) do
      transact(fn ->
        with :ok <- @backend.lock_writer([agent.id]),
             :ok <- deletion_absent(agent.id),
             {:ok, stored} <- create_or_retry_in_transaction(agent, opts) do
          stored
        end
      end)
      |> stored_result()
    end
  end

  def create(_agent, _opts), do: {:error, {:invalid_derived_agent, :expected_derived_agent}}

  @doc "Marks the exact durable Jido Agent provisioning operation ready."
  @spec provisioned(DerivedAgent.t()) :: {:ok, StoredAgent.t()} | {:error, term()}
  def provisioned(%DerivedAgent{} = agent) do
    with :ok <- valid_new_derived_agent(agent) do
      transact(fn ->
        with :ok <- @backend.lock_writer([agent.id]),
             :ok <- deletion_absent(agent.id),
             {:ok, resource} <- read_for_update(agent.id),
             {:ok, provisioning} <- read_provisioning_for_update(agent.id),
             :ok <- matching_provisioning(resource, provisioning, agent),
             {:ok, _provisioning} <- mark_provisioning_ready(provisioning) do
          resource
        end
      end)
      |> stored_result()
    end
  end

  def provisioned(_agent), do: {:error, {:invalid_derived_agent, :expected_derived_agent}}

  @doc "Appends an Agent revised event and replaces one disabled Agent definition."
  @spec revise(DerivedAgent.t(), keyword()) :: {:ok, StoredAgent.t()} | {:error, term()}
  def revise(agent, opts \\ [])

  def revise(%DerivedAgent{} = agent, opts) when is_list(opts) do
    with :ok <- valid_new_derived_agent(agent) do
      transact(fn ->
        with :ok <- @backend.lock_writer([agent.id]),
             :ok <- deletion_absent(agent.id),
             {:ok, current} <- read_for_update(agent.id),
             :ok <- provisioning_ready(agent.id),
             :ok <- expected_stream_version(current, opts),
             {:ok, revised} <- revise_in_transaction(current, agent, opts) do
          revised
        end
      end)
      |> stored_result()
    end
  end

  def revise(_agent, _opts), do: {:error, {:invalid_derived_agent, :expected_derived_agent}}

  @doc "Restores one accepted definition as a new append-only head."
  @spec restore(String.t(), pos_integer(), DerivedAgent.t(), keyword()) ::
          {:ok, StoredAgent.t()} | {:error, term()}
  def restore(id, definition_version, agent, opts \\ [])

  def restore(id, definition_version, %DerivedAgent{} = agent, opts)
      when is_binary(id) and is_integer(definition_version) and definition_version > 0 and
             is_list(opts) do
    with :ok <- valid_new_derived_agent(agent),
         :ok <- matching_agent_id(id, agent.id) do
      transact(fn ->
        with :ok <- @backend.lock_writer([id]),
             :ok <- deletion_absent(id),
             {:ok, current} <- read_for_update(id),
             :ok <- provisioning_ready(id),
             :ok <- expected_stream_version(current, opts),
             {:ok, restored} <-
               restore_in_transaction(current, definition_version, agent, opts) do
          restored
        end
      end)
      |> stored_result()
    end
  end

  def restore(_id, _definition_version, _agent, _opts),
    do: {:error, :invalid_agent_definition_version}

  @doc false
  @spec restore_source(String.t(), pos_integer(), keyword()) ::
          {:ok, {StoredAgent.t(), map()}} | {:error, term()}
  def restore_source(id, definition_version, opts \\ [])

  def restore_source(id, definition_version, opts)
      when is_binary(id) and is_integer(definition_version) and definition_version > 0 and
             is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           :ok <- deletion_absent(id),
           {:ok, current} <- read_for_update(id),
           :ok <- provisioning_ready(id),
           :ok <- expected_stream_version(current, opts),
           {:ok, source} <- read_definition_event(id, definition_version) do
        {current, source.data["definition"]}
      end
    end)
    |> case do
      {:ok, {%Agent{} = current, document}} when is_map(document) ->
        {:ok, {StoredAgent.from_record(current, :ready), document}}

      {:error, _reason} = error ->
        error

      _other ->
        {:error, @storage_error}
    end
  end

  def restore_source(_id, _definition_version, _opts),
    do: {:error, :invalid_agent_definition_version}

  @doc "Appends an Agent enabled event once and enables the Agent projection."
  @spec enable(String.t(), keyword()) :: {:ok, StoredAgent.t()} | {:error, term()}
  def enable(id, opts \\ [])

  def enable(id, opts) when is_binary(id) and is_list(opts) do
    result =
      transact(fn ->
        with :ok <- @backend.lock_writer([id]),
             :ok <- deletion_absent(id),
             {:ok, agent} <- read_for_update(id),
             :ok <- provisioning_ready(id),
             :ok <- expected_stream_version(agent, opts),
             :ok <- definition_ready(agent) do
          if agent.enabled do
            agent
          else
            enable_in_transaction(agent, opts)
          end
        end
      end)
      |> stored_result()

    case result do
      {:error, :agent_storage_error} = error ->
        case get(id) do
          {:ok, %StoredAgent{enabled: true} = agent} -> {:ok, agent}
          _other -> error
        end

      other ->
        other
    end
  end

  def enable(_id, _opts), do: {:error, :agent_not_found}

  @doc "Appends an Agent disabled event once and disables the Agent projection."
  @spec disable(String.t(), keyword()) :: {:ok, StoredAgent.t()} | {:error, term()}
  def disable(id, opts \\ [])

  def disable(id, opts) when is_binary(id) and is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           :ok <- deletion_absent(id),
           {:ok, agent} <- read_for_update(id),
           :ok <- expected_stream_version(agent, opts) do
        if agent.enabled do
          disable_in_transaction(agent, opts)
        else
          agent
        end
      end
    end)
    |> stored_result()
  end

  def disable(_id, _opts), do: {:error, :agent_not_found}

  @doc false
  @spec set_activation(String.t(), :eager | :lazy, keyword()) ::
          {:ok, StoredAgent.t()} | {:error, term()}
  def set_activation(id, activation, opts \\ [])

  def set_activation(id, activation, opts)
      when is_binary(id) and activation in [:eager, :lazy] and is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           :ok <- deletion_absent(id),
           {:ok, agent} <- read_for_update(id),
           :ok <- provisioning_ready(id),
           :ok <- expected_stream_version(agent, opts),
           :ok <- definition_ready(agent),
           :ok <- agent_disabled(agent) do
        if agent.activation == activation do
          agent
        else
          activation_changed_in_transaction(agent, activation, opts)
        end
      end
    end)
    |> stored_result()
  end

  def set_activation(_id, _activation, _opts), do: {:error, :invalid_agent_activation}

  @doc false
  @spec definition_prepared(String.t(), pos_integer(), keyword()) ::
          {:ok, StoredAgent.t()} | {:error, term()}
  def definition_prepared(id, definition_version, opts \\ [])

  def definition_prepared(id, definition_version, opts)
      when is_binary(id) and is_integer(definition_version) and definition_version > 0 and
             is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           :ok <- deletion_absent(id),
           {:ok, agent} <- read_for_update(id),
           :ok <- provisioning_ready(id),
           :ok <- expected_stream_version(agent, opts),
           :ok <- pending_definition(agent, definition_version) do
        definition_prepared_in_transaction(agent, opts)
      end
    end)
    |> stored_result()
  end

  def definition_prepared(_id, _definition_version, _opts),
    do: {:error, :invalid_agent_definition_version}

  @doc "Appends an Agent archived event and removes its disabled projection."
  @spec archive(String.t(), keyword()) :: :ok | {:error, term()}
  def archive(id, opts \\ [])

  def archive(id, opts) when is_binary(id) and is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           :ok <- deletion_absent(id) do
        case read_for_update_optional(id) do
          {:ok, nil} ->
            with :ok <- already_archived(id, opts),
                 :ok <- destroy_agent_schedules(id),
                 :ok <- run_step(opts, :after_schedules) do
              :ok
            end

          {:ok, agent} ->
            with :ok <- expected_stream_version(agent, opts),
                 :ok <- provisioning_ready(id),
                 :ok <- definition_ready(agent),
                 do: archive_in_transaction(agent, opts)

          {:error, _reason} = error ->
            error
        end
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, _reason} = error -> error
    end
  end

  def archive(_id, _opts), do: {:error, :agent_not_found}

  @doc "Creates and enables every missing Agent in one transaction."
  @spec import_missing([DerivedAgent.t()], keyword()) :: :ok | {:error, term()}
  def import_missing(agents, opts \\ [])

  def import_missing(agents, opts) when is_list(agents) and is_list(opts) do
    with :ok <- validate_new_derived_agents(agents) do
      ids = agents |> Enum.map(& &1.id) |> Enum.sort()

      transact(fn ->
        with :ok <- @backend.lock_writer(ids),
             :ok <- deletions_absent(ids),
             {:ok, existing_agents} <- existing_agents(ids),
             {:ok, existing_streams} <- existing_streams(ids),
             :ok <- import_agents(agents, existing_agents, existing_streams, opts) do
          :ok
        end
      end)
      |> case do
        {:ok, :ok} -> :ok
        {:error, _reason} = error -> error
      end
    end
  end

  def import_missing(_agents, _opts),
    do: {:error, {:invalid_derived_agent, :expected_derived_agent_list}}

  @doc "Rebuilds the Agent projection from the complete accepted event stream."
  @spec rebuild(keyword()) ::
          {:ok, %{agents: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild(opts \\ []) when is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_rebuild(),
           {:ok, events} <- read_events(),
           {:ok, agents} <- replay(events),
           :ok <- replace_projection(agents, opts) do
        %{agents: length(agents), events: length(events)}
      end
    end)
  end

  @doc false
  @spec transaction_contract() :: :ok | {:error, :agent_storage_error}
  def transaction_contract do
    if @backend.transaction_contract?(
         [Agent, AgentDeletion, AgentEvent, AgentOperation, AgentProvisioning, Schedule],
         @storage.repo
       ),
       do: :ok,
       else: {:error, @storage_error}
  end

  @doc false
  @spec audit_snapshot() :: {:ok, map()} | {:error, term()}
  def audit_snapshot do
    transact(fn ->
      with :ok <- @backend.lock_rebuild(),
           {:ok, agents} <- read_audit_agents(),
           {:ok, events} <- read_audit_events(),
           {:ok, replayed} <- replay(events),
           :ok <- matching_projection(agents, replayed) do
        %{
          agents: agents,
          events: Enum.map(events, &EventCodec.audit_value/1),
          replayed: replayed,
          schema: %{
            agents: resource_attributes(Agent),
            events: resource_attributes(AgentEvent)
          }
        }
      end
    end)
  end

  defp create_or_retry_in_transaction(agent, opts) do
    case read_for_update_optional(agent.id) do
      {:ok, nil} -> create_in_transaction(agent, opts)
      {:ok, resource} -> exact_create_retry(resource, agent)
      {:error, _reason} = error -> error
    end
  end

  defp create_in_transaction(agent, opts) do
    attrs = agent_attributes(agent)

    with {:ok, _event} <- create_event(EventCodec.created(agent)),
         :ok <- run_step(opts, :after_event),
         {:ok, stored} <- create_agent(attrs),
         :ok <- run_step(opts, :after_projection),
         {:ok, _provisioning} <- create_provisioning(agent),
         :ok <- run_step(opts, :after_provisioning) do
      {:ok, stored}
    end
  end

  defp exact_create_retry(resource, agent) do
    with {:ok, provisioning} <- read_provisioning_for_update(agent.id),
         :ok <- matching_provisioning(resource, provisioning, agent) do
      {:ok, resource}
    end
  end

  defp revise_in_transaction(current, revised, opts) do
    current_document = current |> StoredAgent.from_record() |> StoredAgent.document()

    with {:ok, state_policy, definition_status} <- definition_transition(opts) do
      cond do
        current.definition_status == :reset_pending ->
          pending_revision_retry(current, revised, state_policy, opts)

        current.enabled ->
          halt(:agent_must_be_disabled)

        current_document == revised.document ->
          {:ok, current}

        true ->
          append_revision(current, revised, state_policy, definition_status, opts)
      end
    end
  end

  defp restore_in_transaction(current, definition_version, restored, opts) do
    with {:ok, state_policy, definition_status} <- definition_transition(opts) do
      cond do
        current.definition_status == :reset_pending ->
          pending_revision_retry(current, restored, state_policy, opts)

        current.enabled ->
          halt(:agent_must_be_disabled)

        true ->
          with {:ok, source} <- read_definition_event(current.id, definition_version),
               :ok <- matching_restored_document(source, restored.document) do
            if definition_version == current.definition_version do
              {:ok, current}
            else
              append_revision(
                current,
                restored,
                state_policy,
                definition_status,
                Keyword.put(opts, :restored_from_definition_version, definition_version)
              )
            end
          end
      end
    end
  end

  defp append_revision(current, revised, state_policy, definition_status, opts) do
    stream_version = current.stream_version + 1
    definition_version = current.definition_version + 1

    attrs =
      StoredAgent.revised_attributes(
        revised.document,
        current.activation,
        stream_version,
        definition_version,
        definition_status
      )

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: current.id,
             subject_version: stream_version,
             event_type: @revised,
             event_version: @event_version,
             data:
               EventCodec.revision_data(
                 revised.document,
                 definition_version,
                 definition_status,
                 state_policy,
                 opts
               ),
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, agent} <- update_agent(current, Map.drop(attrs, [:id])),
         :ok <- run_step(opts, :after_projection) do
      {:ok, agent}
    end
  end

  defp pending_revision_retry(current, revised, state_policy, opts) do
    current_document = current |> StoredAgent.from_record() |> StoredAgent.document()

    with {:ok, _expected_stream_version} <- Keyword.fetch(opts, :expected_stream_version),
         {:ok, event} <- read_definition_event(current.id, current.definition_version),
         true <-
           state_policy == :reset and current_document == revised.document and
             event.data["state_policy"] == "reset" and
             event.data["restored_from_definition_version"] ==
               Keyword.get(opts, :restored_from_definition_version) do
      {:ok, current}
    else
      :error -> halt(:agent_definition_reset_conflict)
      false -> halt(:agent_definition_reset_conflict)
      {:error, _reason} = error -> error
    end
  end

  defp enable_in_transaction(agent, opts) do
    stream_version = agent.stream_version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: agent.id,
             subject_version: stream_version,
             event_type: @enabled,
             event_version: @event_version,
             data: %{"enabled" => true},
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, enabled} <-
           update_agent(agent, %{enabled: true, stream_version: stream_version}),
         :ok <- run_step(opts, :after_projection) do
      enabled
    end
  end

  defp disable_in_transaction(agent, opts) do
    stream_version = agent.stream_version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: agent.id,
             subject_version: stream_version,
             event_type: @disabled,
             event_version: @event_version,
             data: %{"enabled" => false},
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, disabled} <-
           update_agent(agent, %{enabled: false, stream_version: stream_version}),
         :ok <- run_step(opts, :after_projection) do
      disabled
    end
  end

  defp activation_changed_in_transaction(agent, activation, opts) do
    stream_version = agent.stream_version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: agent.id,
             subject_version: stream_version,
             event_type: @activation_changed,
             event_version: @event_version,
             data: %{"activation" => Atom.to_string(activation)},
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, changed} <-
           update_agent(agent, %{activation: activation, stream_version: stream_version}),
         :ok <- run_step(opts, :after_projection) do
      changed
    end
  end

  defp definition_prepared_in_transaction(agent, opts) do
    stream_version = agent.stream_version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: agent.id,
             subject_version: stream_version,
             event_type: @definition_prepared,
             event_version: @event_version,
             data: %{
               "definition_version" => agent.definition_version,
               "definition_status" => "ready"
             },
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, prepared} <-
           update_agent(agent, %{definition_status: :ready, stream_version: stream_version}),
         :ok <- run_step(opts, :after_projection) do
      prepared
    end
  end

  defp archive_in_transaction(%Agent{enabled: true}, _opts), do: halt(:agent_must_be_disabled)

  defp archive_in_transaction(agent, opts) do
    stream_version = agent.stream_version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: agent.id,
             subject_version: stream_version,
             event_type: @archived,
             event_version: @event_version,
             data: %{"archived" => true},
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         :ok <- Ash.destroy(agent, domain: Domain, authorize?: false),
         :ok <- run_step(opts, :after_projection),
         :ok <- destroy_agent_provisioning(agent.id),
         :ok <- destroy_agent_schedules(agent.id),
         :ok <- run_step(opts, :after_schedules) do
      :ok
    end
  end

  defp destroy_agent_schedules(agent_id) do
    query =
      Schedule
      |> Ash.Query.filter(agent_id == ^agent_id)
      |> Ash.Query.sort(:id)

    case Ash.read(
           query,
           [domain: Domain, authorize?: false] ++ @backend.read_lock_options()
         ) do
      {:ok, schedules} ->
        Enum.reduce_while(schedules, :ok, fn schedule, :ok ->
          case Ash.destroy(schedule, domain: Domain, authorize?: false) do
            :ok -> {:cont, :ok}
            {:ok, _schedule} -> {:cont, :ok}
            {:error, _error} -> {:halt, halt(@storage_error)}
          end
        end)

      {:error, _error} ->
        halt(@storage_error)
    end
  end

  defp destroy_agent_provisioning(agent_id) do
    case Ash.get(AgentProvisioning, agent_id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} ->
        :ok

      {:ok, provisioning} ->
        case Ash.destroy(provisioning, domain: Domain, authorize?: false) do
          :ok -> :ok
          {:ok, _provisioning} -> :ok
          {:error, _error} -> halt(@storage_error)
        end

      {:error, _error} ->
        halt(@storage_error)
    end
  end

  defp agent_attributes(agent) do
    StoredAgent.attributes_from_document(agent.document, agent.activation)
  end

  defp create_event(attrs) do
    AgentEvent
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: Domain, authorize?: false)
  end

  defp create_agent(attrs) do
    Agent
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: Domain, authorize?: false)
  end

  defp create_provisioning(agent) do
    AgentProvisioning
    |> Ash.Changeset.for_create(:create, %{
      agent_id: agent.id,
      definition_fingerprint: definition_fingerprint(agent),
      status: :pending
    })
    |> Ash.create(domain: Domain, authorize?: false)
  end

  defp create_deletion(agent) do
    stored = StoredAgent.from_record(agent, :ready)

    AgentDeletion
    |> Ash.Changeset.for_create(:create, %{
      agent_id: agent.id,
      state: :blocking,
      definition_fingerprint:
        definition_fingerprint(%{
          document: StoredAgent.document(stored),
          activation: agent.activation
        }),
      last_stream_version: agent.stream_version,
      last_definition_version: agent.definition_version
    })
    |> Ash.create(domain: Domain, authorize?: false)
  end

  defp mark_provisioning_ready(%AgentProvisioning{status: :ready} = provisioning),
    do: {:ok, provisioning}

  defp mark_provisioning_ready(%AgentProvisioning{} = provisioning) do
    provisioning
    |> Ash.Changeset.for_update(:update, %{status: :ready})
    |> Ash.update(domain: Domain, authorize?: false)
  end

  defp create_replayed_agent(%StoredAgent{} = agent) do
    changeset =
      Agent
      |> Ash.Changeset.for_create(
        :create,
        StoredAgent.canonical(agent)
      )
      |> Ash.Changeset.force_change_attribute(:inserted_at, agent.inserted_at)
      |> Ash.Changeset.force_change_attribute(:updated_at, agent.updated_at)

    Ash.create(changeset, domain: Domain, authorize?: false)
  end

  defp replace_replayed_agent(resource, %StoredAgent{} = agent) do
    attrs = StoredAgent.canonical(agent)

    changeset =
      resource
      |> Ash.Changeset.for_update(:update, Map.drop(attrs, [:id, :inserted_at, :updated_at]))
      |> Ash.Changeset.force_change_attribute(:inserted_at, agent.inserted_at)
      |> Ash.Changeset.force_change_attribute(:updated_at, agent.updated_at)

    Ash.update(changeset, domain: Domain, authorize?: false)
  end

  defp update_agent(agent, attrs) do
    agent
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
  end

  defp update_deletion(deletion, attrs) do
    deletion
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
  end

  defp disable_for_deletion(%Agent{enabled: false} = agent), do: {:ok, agent}

  defp disable_for_deletion(%Agent{} = agent) do
    case disable_in_transaction(agent, []) do
      %Agent{} = disabled -> {:ok, disabled}
      {:error, _reason} = error -> error
    end
  end

  defp get_agent(id) do
    case Ash.get(Agent, id, domain: Domain, authorize?: false, not_found_error?: false) do
      {:ok, nil} -> {:error, :agent_not_found}
      {:ok, resource} -> stored_agent(resource)
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp deletion_ids do
    AgentDeletion
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, deletions} -> {:ok, MapSet.new(deletions, & &1.agent_id)}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp read_deletion_for_update(id) do
    Ash.get(
      AgentDeletion,
      id,
      [domain: Domain, authorize?: false, not_found_error?: false] ++
        @backend.read_lock_options()
    )
    |> case do
      {:ok, deletion} -> {:ok, deletion}
      {:error, _error} -> halt(@storage_error)
    end
  end

  defp required_deletion_for_update(id) do
    case read_deletion_for_update(id) do
      {:ok, nil} -> halt(:agent_deletion_not_found)
      {:ok, %AgentDeletion{} = deletion} -> {:ok, deletion}
      {:error, _reason} = error -> error
    end
  end

  defp deletion_absent(id) do
    case read_deletion_for_update(id) do
      {:ok, nil} -> :ok
      {:ok, %AgentDeletion{state: :completed}} -> halt(:agent_deleted)
      {:ok, %AgentDeletion{}} -> halt(:agent_deleting)
      {:error, _reason} = error -> error
    end
  end

  defp deletions_absent(ids) do
    Enum.reduce_while(ids, :ok, fn id, :ok ->
      case deletion_absent(id) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp advance_deletion(id, expected, next, attrs) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           {:ok, %AgentDeletion{} = deletion} <- required_deletion_for_update(id) do
        cond do
          deletion.state == expected ->
            case update_deletion(deletion, Map.put(attrs, :state, next)) do
              {:ok, updated} -> updated
              {:error, _error} -> halt(@storage_error)
            end

          deletion_rank(deletion.state) >= deletion_rank(next) ->
            deletion

          true ->
            halt({:invalid_agent_deletion_state, deletion.state})
        end
      end
    end)
    |> deletion_result()
  end

  defp deletion_rank(:blocking), do: 0
  defp deletion_rank(:inactive), do: 1
  defp deletion_rank(:runtime_deleted), do: 2
  defp deletion_rank(:completed), do: 3

  defp destroy_agent_projection(id) do
    case read_for_update_optional(id) do
      {:ok, nil} -> :ok
      {:ok, agent} -> destroy_record(agent)
      {:error, _reason} -> halt(@storage_error)
    end
  end

  defp destroy_agent_records(AgentOperation, agent_id: agent_id) do
    query = Ash.Query.filter(AgentOperation, agent_id == ^agent_id)
    destroy_agent_query(query)
  end

  defp destroy_agent_records(Schedule, agent_id: agent_id) do
    query = Ash.Query.filter(Schedule, agent_id == ^agent_id)
    destroy_agent_query(query)
  end

  defp destroy_agent_records(AgentEvent, subject_type: subject_type, subject_id: subject_id) do
    query =
      Ash.Query.filter(
        AgentEvent,
        subject_type == ^subject_type and subject_id == ^subject_id
      )

    destroy_agent_query(query)
  end

  defp destroy_agent_query(query) do
    case Ash.read(query, [domain: Domain, authorize?: false] ++ @backend.read_lock_options()) do
      {:ok, records} -> Enum.reduce_while(records, :ok, &destroy_each/2)
      {:error, _error} -> halt(@storage_error)
    end
  end

  defp destroy_each(record, :ok) do
    case destroy_record(record) do
      :ok -> {:cont, :ok}
      {:error, _reason} = error -> {:halt, error}
    end
  end

  defp destroy_record(record) do
    case Ash.destroy(record, domain: Domain, authorize?: false) do
      :ok -> :ok
      {:ok, _record} -> :ok
      {:error, _error} -> halt(@storage_error)
    end
  end

  defp read_for_update(id) do
    case read_for_update_optional(id) do
      {:ok, nil} -> halt(:agent_not_found)
      {:ok, agent} -> {:ok, agent}
      {:error, _error} = error -> error
    end
  end

  defp read_for_update_optional(id) do
    Ash.get(
      Agent,
      id,
      [domain: Domain, authorize?: false, not_found_error?: false] ++
        @backend.read_lock_options()
    )
  end

  defp read_provisioning_for_update(id) do
    case Ash.get(
           AgentProvisioning,
           id,
           [domain: Domain, authorize?: false, not_found_error?: false] ++
             @backend.read_lock_options()
         ) do
      {:ok, nil} -> halt(:agent_provisioning_missing)
      {:ok, provisioning} -> {:ok, provisioning}
      {:error, _error} -> halt(@storage_error)
    end
  end

  defp read_provisioning(id) do
    case Ash.get(AgentProvisioning, id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} -> {:error, :agent_provisioning_missing}
      {:ok, provisioning} -> {:ok, provisioning}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp stored_agent(resource) do
    with {:ok, provisioning} <- read_provisioning(resource.id) do
      {:ok, StoredAgent.from_record(resource, provisioning.status)}
    end
  end

  defp stored_agents([]), do: {:ok, []}

  defp stored_agents(resources) do
    ids = Enum.map(resources, & &1.id)

    AgentProvisioning
    |> Ash.Query.filter(agent_id in ^ids)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, provisionings} when length(provisionings) == length(resources) ->
        by_id = Map.new(provisionings, &{&1.agent_id, &1.status})

        {:ok,
         Enum.map(resources, fn resource ->
           StoredAgent.from_record(resource, Map.fetch!(by_id, resource.id))
         end)}

      {:ok, _provisionings} ->
        {:error, :agent_provisioning_missing}

      {:error, _error} ->
        {:error, @storage_error}
    end
  end

  defp matching_provisioning(resource, provisioning, agent) do
    stored = StoredAgent.from_record(resource, provisioning.status)

    if StoredAgent.document(stored) == agent.document and
         stored.activation == agent.activation and
         provisioning.definition_fingerprint == definition_fingerprint(agent) do
      :ok
    else
      halt({:agent_provisioning_conflict, agent.id})
    end
  end

  defp definition_fingerprint(agent) do
    :sha256
    |> :crypto.hash(:erlang.term_to_binary({agent.document, agent.activation}))
    |> Base.encode16(case: :lower)
  end

  defp already_archived(id, opts) do
    AgentEvent
    |> Ash.Query.filter(subject_type: @subject_type, subject_id: id, event_type: @archived)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, [%AgentEvent{} = event | _events]} -> expected_archived_version(event, opts)
      {:ok, []} -> halt(:agent_not_found)
      {:error, _error} = error -> error
    end
  end

  defp expected_archived_version(event, opts) do
    case Keyword.fetch(opts, :expected_stream_version) do
      :error ->
        :ok

      {:ok, expected} when expected + 1 == event.subject_version ->
        :ok

      {:ok, expected} ->
        halt({:agent_stream_version_conflict, event.subject_id, expected, event.subject_version})
    end
  end

  defp existing_agents([]), do: {:ok, %{}}

  defp existing_agents(ids) do
    Agent
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, agents} -> {:ok, Map.new(agents, &{&1.id, &1})}
      {:error, _error} = error -> error
    end
  end

  defp existing_streams([]), do: {:ok, %{}}

  defp existing_streams(ids) do
    AgentEvent
    |> Ash.Query.filter(subject_type == ^@subject_type and subject_id in ^ids)
    |> Ash.Query.sort([:subject_id, :subject_version, :id])
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, events} ->
        {:ok, Map.new(events, &{&1.subject_id, &1.event_type})}

      {:error, _error} = error ->
        error
    end
  end

  defp import_agents(agents, existing_agents, existing_streams, opts) do
    Enum.reduce_while(agents, :ok, fn agent, :ok ->
      case Map.get(existing_agents, agent.id) do
        %Agent{definition_status: :reset_pending} ->
          {:halt, halt({:agent_import_failed, agent.id, :agent_definition_pending})}

        %Agent{} ->
          {:cont, :ok}

        nil ->
          case Map.get(existing_streams, agent.id) do
            nil ->
              case create_and_enable_in_transaction(agent, opts) do
                {:ok, _agent} -> {:cont, :ok}
                {:error, reason} -> {:halt, halt({:agent_import_failed, agent.id, reason})}
              end

            @archived ->
              {:cont, :ok}

            _event_type ->
              {:halt, halt({:agent_import_failed, agent.id, :agent_projection_missing})}
          end
      end
    end)
  end

  defp create_and_enable_in_transaction(derived, opts) do
    with {:ok, agent} <- create_in_transaction(derived, opts) do
      case enable_in_transaction(agent, opts) do
        %Agent{} = enabled -> {:ok, enabled}
        {:error, _reason} = error -> error
      end
    end
  end

  defp read_events do
    AgentEvent
    |> Ash.Query.filter(subject_type: @subject_type)
    |> Ash.Query.sort([:subject_id, :subject_version, :id])
    |> Ash.read(domain: Domain, authorize?: false)
  end

  defp read_definition_events(id) do
    AgentEvent
    |> Ash.Query.filter(
      subject_type: @subject_type,
      subject_id: id,
      event_type: [in: [@created, @revised]]
    )
    |> Ash.Query.sort([:subject_version, :id])
    |> Ash.read(domain: Domain, authorize?: false)
  end

  defp read_agent_events(id) do
    AgentEvent
    |> Ash.Query.filter(subject_type: @subject_type, subject_id: id)
    |> Ash.Query.sort([:subject_version, :id])
    |> Ash.read(domain: Domain, authorize?: false)
  end

  defp read_definition_event(id, definition_version) do
    case read_definition_events(id) do
      {:ok, events} ->
        case Enum.find(events, &(&1.data["definition_version"] == definition_version)) do
          nil -> halt({:agent_definition_not_found, id, definition_version})
          event -> {:ok, event}
        end

      {:error, error} ->
        halt(normalize_error(error))
    end
  end

  defp read_audit_agents do
    case Agent |> Ash.Query.sort(:id) |> read_agents() do
      {:ok, agents} -> {:ok, agents}
      {:error, reason} -> halt(reason)
    end
  end

  defp read_audit_events do
    case read_events() do
      {:ok, events} -> {:ok, events}
      {:error, reason} -> halt(normalize_error(reason))
    end
  end

  defp replay(events) do
    case Replay.replay(events) do
      {:ok, agents} -> {:ok, agents}
      {:error, reason} -> halt(reason)
    end
  end

  defp matching_projection(agents, replayed) do
    live = Enum.map(agents, &StoredAgent.canonical/1)
    rebuilt = Enum.map(replayed, &StoredAgent.canonical/1)

    if live == rebuilt, do: :ok, else: halt(:agent_projection_mismatch)
  end

  defp resource_attributes(resource) do
    resource
    |> Ash.Resource.Info.attributes()
    |> Enum.map(&{&1.name, &1.type, &1.allow_nil?})
    |> Enum.sort()
  end

  defp replace_projection(agents, opts) do
    with {:ok, current} <- Ash.read(Agent, domain: Domain, authorize?: false),
         current_by_id = Map.new(current, &{&1.id, &1}),
         desired_ids = MapSet.new(agents, & &1.id),
         stale = Enum.reject(current, &MapSet.member?(desired_ids, &1.id)),
         :ok <- destroy_agents(stale),
         :ok <- run_step(opts, :after_projection_delete),
         :ok <- replace_agents(agents, current_by_id),
         :ok <- run_step(opts, :after_projection) do
      :ok
    end
  end

  defp destroy_agents(agents) do
    Enum.reduce_while(agents, :ok, fn agent, :ok ->
      case Ash.destroy(agent, domain: Domain, authorize?: false) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp replace_agents(agents, current_by_id) do
    Enum.reduce_while(agents, :ok, fn agent, :ok ->
      result =
        case Map.get(current_by_id, agent.id) do
          nil -> create_replayed_agent(agent)
          resource -> replace_replayed_agent(resource, agent)
        end

      case result do
        {:ok, _resource} -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp valid_operation_input(agent_id, idempotency_key, signal) do
    cond do
      not valid_id?(agent_id) -> {:error, :invalid_agent_operation}
      not valid_idempotency_key?(idempotency_key) -> {:error, :invalid_agent_operation}
      map_size(signal) == 0 -> {:error, :invalid_agent_operation}
      true -> :ok
    end
  end

  defp valid_idempotency_key?(key), do: byte_size(key) in 1..255

  defp read_operation_by_key(agent_id, idempotency_key) do
    AgentOperation
    |> Ash.Query.filter(agent_id == ^agent_id and idempotency_key == ^idempotency_key)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, []} -> {:ok, nil}
      {:ok, [operation]} -> {:ok, operation}
      {:ok, _operations} -> {:error, @storage_error}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp create_operation(agent_id, idempotency_key, signal) do
    result =
      AgentOperation
      |> Ash.Changeset.for_create(:create, %{
        id: Ecto.UUID.generate(),
        agent_id: agent_id,
        idempotency_key: idempotency_key,
        signal: signal,
        state: :pending
      })
      |> Ash.create(domain: Domain, authorize?: false)

    case result do
      {:ok, operation} -> {:ok, Operation.from_record(operation)}
      {:error, _error} -> retry_operation_create(agent_id, idempotency_key, signal)
    end
  end

  defp retry_operation_create(agent_id, idempotency_key, signal) do
    case read_operation_by_key(agent_id, idempotency_key) do
      {:ok, nil} -> {:error, @storage_error}
      {:ok, operation} -> exact_operation(operation, signal)
      {:error, _reason} = error -> error
    end
  end

  defp exact_operation(%AgentOperation{signal: signal} = operation, signal),
    do: {:ok, Operation.from_record(operation)}

  defp exact_operation(%AgentOperation{} = operation, _signal),
    do: {:error, {:agent_operation_idempotency_conflict, operation.id}}

  defp update_operation(operation_id, update) do
    with {:ok, %Operation{agent_id: agent_id}} <- get_operation(operation_id) do
      transact(fn ->
        with :ok <- @backend.lock_writer([agent_id]),
             {:ok, operation} <- read_operation_for_update(operation_id),
             {:ok, updated} <- update.(operation) do
          updated
        end
      end)
      |> operation_result()
    end
  end

  defp read_operation_for_update(operation_id) do
    case Ash.get(
           AgentOperation,
           operation_id,
           [domain: Domain, authorize?: false, not_found_error?: false] ++
             @backend.read_lock_options()
         ) do
      {:ok, nil} -> halt(:agent_operation_not_found)
      {:ok, operation} -> {:ok, operation}
      {:error, _error} -> halt(@storage_error)
    end
  end

  defp update_operation_record(operation, attrs) do
    operation
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false, atomic_upgrade?: false)
  end

  defp operation_result({:ok, %AgentOperation{} = operation}),
    do: {:ok, Operation.from_record(operation)}

  defp operation_result({:error, _reason} = error), do: error

  defp transact(fun) do
    Process.delete(@transaction_error_key)

    result = Ash.transact(@resources, fun, timeout: 15_000)
    original_error = Process.delete(@transaction_error_key)

    case result do
      {:ok, value} -> {:ok, value}
      {:error, _error} when not is_nil(original_error) -> {:error, original_error}
      {:error, error} -> {:error, normalize_error(error)}
    end
  after
    Process.delete(@transaction_error_key)
  end

  defp halt(reason) do
    Process.put(@transaction_error_key, reason)
    {:error, reason}
  end

  defp run_step(opts, step) do
    case Keyword.get(opts, :on_step) do
      nil ->
        :ok

      callback when is_function(callback, 1) ->
        case callback.(step) do
          :ok -> :ok
          {:error, reason} -> halt(reason)
          other -> halt({:invalid_store_step_result, step, other})
        end
    end
  end

  defp expected_stream_version(agent, opts) do
    case Keyword.fetch(opts, :expected_stream_version) do
      :error ->
        :ok

      {:ok, expected} when expected == agent.stream_version ->
        :ok

      {:ok, expected} ->
        halt({:agent_stream_version_conflict, agent.id, expected, agent.stream_version})
    end
  end

  defp definition_ready(%{definition_status: :ready}), do: :ok
  defp definition_ready(_agent), do: halt(:agent_definition_pending)

  defp provisioning_ready(id) do
    with {:ok, provisioning} <- read_provisioning_for_update(id) do
      if provisioning.status == :ready, do: :ok, else: halt(:agent_provisioning_pending)
    end
  end

  defp agent_disabled(%{enabled: false}), do: :ok
  defp agent_disabled(_agent), do: halt(:agent_must_be_disabled)

  defp pending_definition(
         %{
           enabled: false,
           definition_status: :reset_pending,
           definition_version: definition_version
         },
         definition_version
       ),
       do: :ok

  defp pending_definition(%{definition_status: :reset_pending}, _version),
    do: halt(:agent_definition_version_conflict)

  defp pending_definition(_agent, _version), do: halt(:agent_definition_not_pending)

  defp definition_transition(opts) do
    case Keyword.get(opts, :state_policy, :preserve) do
      :preserve -> {:ok, :preserve, :ready}
      :reset -> {:ok, :reset, :reset_pending}
      policy -> halt({:unsupported_agent_state_policy, policy})
    end
  end

  defp matching_agent_id(id, id), do: :ok
  defp matching_agent_id(_expected, _actual), do: {:error, :agent_identity_mismatch}

  defp matching_restored_document(%AgentEvent{data: %{"definition" => document}}, document),
    do: :ok

  defp matching_restored_document(_event, _document),
    do: halt(:agent_definition_restore_conflict)

  defp stored_result({:ok, %Agent{} = resource}), do: stored_agent(resource)

  defp stored_result({:error, _reason} = error), do: error

  defp deletion_result({:ok, %AgentDeletion{} = record}),
    do: {:ok, Deletion.from_record(record)}

  defp deletion_result({:error, _reason} = error), do: error

  defp normalize_error(error) do
    if Ash.Error.ash_error?(error), do: @storage_error, else: error
  end

  defp validate_new_derived_agents(agents) do
    Enum.reduce_while(agents, :ok, fn agent, :ok ->
      case valid_new_derived_agent(agent) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp valid_new_derived_agent(agent) do
    with :ok <- DerivedAgent.validate(agent) do
      if agent.enabled,
        do: {:error, {:invalid_derived_agent, :store_requires_disabled_agent}},
        else: :ok
    end
  end

  defp valid_id?(id), do: byte_size(id) <= 64 and Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id)
end
