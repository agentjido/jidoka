defmodule Jidoka.Agents do
  use Boundary,
    deps: [Jidoka.{Capabilities, Jido, Repo, Runtime, Storage}],
    exports: [Deletion, Operation, ScheduleCoordinator]

  @moduledoc """
  Owns durable Agents and joins them to current Runtime observations.

  Each Agent has one stable ID, its own copied definition, durable runtime
  intent, and one Jido checkpoint identity. `Jidoka.Runtime` remains the only
  owner of live Jido Agent processes.
  """

  alias Jido.Signal
  alias Jido.Signal.Codec, as: SignalCodec
  alias Jidoka.Agents.{Deletion, DerivedAgent, Lowerer, Operation, Store, StoredAgent, View}
  alias Jidoka.Agents.{ScheduleDispatcher, Schedules}
  alias Jidoka.Capabilities
  alias Jidoka.Runtime

  @type agent_status :: :saved | :pending | :dormant | :hibernated | :running | :unavailable
  @type call_result :: map()
  @type stored_view :: %{
          required(:document) => map(),
          required(:stream_version) => pos_integer(),
          required(:definition_version) => pos_integer(),
          required(:definition_status) => :ready | :reset_pending,
          required(:provisioning_status) => :pending | :ready,
          required(:enabled) => boolean(),
          required(:activation) => :eager | :lazy
        }
  @type derived_view :: %{
          required(:contract) => map(),
          required(:operations) => [map()]
        }
  @type runtime_view :: %{
          required(:lifecycle) => :absent | :dormant | :hibernated | :running | :unavailable,
          required(:materialized) => boolean(),
          required(:running) => boolean(),
          required(:state) => map() | nil,
          required(:error) => map() | nil
        }
  @type agent_view :: %{
          required(:id) => String.t(),
          required(:name) => String.t(),
          required(:description) => String.t(),
          required(:source) => :data_defined,
          required(:status) => agent_status(),
          required(:stored) => stored_view(),
          required(:derived) => derived_view(),
          required(:runtime) => runtime_view()
        }
  @type definition_history_entry :: %{
          required(:definition_version) => pos_integer(),
          required(:stream_version) => pos_integer(),
          required(:document) => map(),
          required(:created_at) => DateTime.t(),
          optional(:state_policy) => :preserve | :reset,
          optional(:restored_from_definition_version) => pos_integer()
        }
  @type event_history_entry :: %{
          required(:stream_version) => pos_integer(),
          required(:event_type) => String.t(),
          required(:event_version) => pos_integer(),
          required(:data) => map(),
          required(:metadata) => map(),
          required(:occurred_at) => DateTime.t()
        }

  @doc "Returns current trusted choices for the basic bot builder."
  @spec bot_builder_options() :: map()
  defdelegate bot_builder_options(), to: Jidoka.Agents.BotBuilder, as: :options

  @doc "Validates and saves one catalog-backed bot."
  @spec create_bot(map()) :: {:ok, agent_view()} | {:error, map()}
  defdelegate create_bot(params), to: Jidoka.Agents.BotBuilder, as: :create

  @doc "Builds and validates one canonical Agent document from a capability definition."
  @spec instantiate(String.t(), map() | keyword()) :: {:ok, map()} | {:error, term()}
  def instantiate(definition_id, attrs) do
    with {:ok, document} <- Capabilities.instantiate_agent(definition_id, attrs),
         do: validate(document)
  end

  @doc "Creates one disabled Agent without changing Runtime."
  @spec create(map(), keyword()) :: {:ok, agent_view()} | {:error, term()}
  def create(attrs, opts \\ [])

  def create(attrs, opts) when is_list(opts) do
    if Keyword.keyword?(opts) do
      with {:ok, derived} <- Lowerer.lower(attrs, Keyword.take(opts, [:activation])),
           {:ok, agent} <- provision_agent(derived, opts) do
        view(agent, opts)
      end
    else
      invalid("Agent create options must be a keyword list")
    end
  end

  def create(_attrs, _opts), do: invalid("Agent create options must be a keyword list")

  @doc "Creates and enables one Agent."
  @spec create_and_enable(map(), keyword()) :: {:ok, agent_view()} | {:error, term()}
  def create_and_enable(attrs, opts \\ [])

  def create_and_enable(attrs, opts) when is_list(opts) do
    with :ok <- keyword_options(opts, "Agent create and enable options"),
         {:ok, created} <- create(attrs, Keyword.delete(opts, :expected_stream_version)),
         do:
           enable(
             created.id,
             Keyword.put(opts, :expected_stream_version, created.stored.stream_version)
           )
  end

  def create_and_enable(_attrs, _opts),
    do: invalid("Agent create and enable options must be a keyword list")

  @doc "Replaces the canonical definition of one disabled Agent."
  @spec revise(String.t(), map(), keyword()) :: {:ok, agent_view()} | {:error, term()}
  def revise(id, attrs, opts \\ [])

  def revise(id, attrs, opts) when is_binary(id) and is_map(attrs) and is_list(opts) do
    with :ok <- definition_options(opts, "Agent revision options"),
         {:ok, state_policy} <- state_policy(opts) do
      with_runtime_reconciliation(opts, fn ->
        with_definition_command(id, state_policy, opts, fn ->
          with {:ok, current} <- Store.get(id),
               {:ok, derived} <- Lowerer.lower(attrs, activation: current.activation),
               :ok <- matching_identity(id, derived.id),
               do: revise_definition(current, derived, state_policy, opts)
        end)
      end)
    end
  end

  def revise(id, attrs, _opts) when is_binary(id) and is_map(attrs),
    do: invalid("Agent revision options must be a keyword list")

  def revise(_id, _attrs, _opts),
    do: invalid("Agent revision requires a string identity and map document")

  @doc "Returns accepted canonical definition versions in ascending order."
  @spec definition_history(String.t()) ::
          {:ok, [definition_history_entry()]} | {:error, term()}
  def definition_history(id) when is_binary(id), do: Store.definition_history(id)
  def definition_history(_id), do: {:error, :agent_not_found}

  @doc "Returns the durable event history for one Agent in stream order."
  @spec event_history(String.t()) :: {:ok, [event_history_entry()]} | {:error, term()}
  def event_history(id) when is_binary(id), do: Store.event_history(id)
  def event_history(_id), do: {:error, :agent_not_found}

  @doc "Restores one historical definition as a new head version."
  @spec restore(String.t(), pos_integer(), keyword()) ::
          {:ok, agent_view()} | {:error, term()}
  def restore(id, definition_version, opts \\ [])

  def restore(id, definition_version, opts)
      when is_binary(id) and is_integer(definition_version) and definition_version > 0 and
             is_list(opts) do
    with :ok <- definition_options(opts, "Agent restore options"),
         {:ok, state_policy} <- state_policy(opts) do
      with_runtime_reconciliation(opts, fn ->
        with_definition_command(id, state_policy, opts, fn ->
          with {:ok, {current, document}} <-
                 Store.restore_source(id, definition_version, command_opts(opts)),
               {:ok, restored} <- Lowerer.lower(document, activation: current.activation),
               :ok <- matching_identity(id, restored.id),
               do: restore_definition(current, definition_version, restored, state_policy, opts)
        end)
      end)
    end
  end

  def restore(id, definition_version, _opts)
      when is_binary(id) and is_integer(definition_version) and definition_version > 0,
      do: invalid("Agent restore options must be a keyword list")

  def restore(_id, _definition_version, _opts),
    do: {:error, :invalid_agent_definition_version}

  @doc "Changes activation for one disabled Agent with a ready definition."
  @spec set_activation(String.t(), :eager | :lazy, keyword()) ::
          {:ok, agent_view()} | {:error, term()}
  def set_activation(id, activation, opts \\ [])

  def set_activation(id, activation, opts)
      when is_binary(id) and activation in [:eager, :lazy] and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent activation options"),
         {:ok, agent} <- Store.set_activation(id, activation, command_opts(opts)) do
      view(agent, opts)
    end
  end

  def set_activation(id, activation, _opts)
      when is_binary(id) and activation in [:eager, :lazy],
      do: invalid("Agent activation options must be a keyword list")

  def set_activation(_id, _activation, _opts), do: {:error, :invalid_agent_activation}

  @doc "Validates and returns the canonical form of one Agent document."
  @spec validate(map()) :: {:ok, map()} | {:error, term()}
  def validate(document) do
    with {:ok, derived} <- Lowerer.lower(document), do: {:ok, derived.document}
  end

  @doc "Imports each missing Agent from a complete document set."
  @spec import_missing([map()]) :: :ok | {:error, term()}
  def import_missing(documents) when is_list(documents) do
    with {:ok, derived} <- lower_documents(documents),
         :ok <- unique_derived_ids(derived),
         :ok <- Store.import_missing(derived),
         :ok <- provision_imports(derived),
         do: reconcile()
  end

  def import_missing(_documents),
    do: invalid("Agent import requires a list of Agent documents")

  @doc "Commits enabled intent, reconciles Runtime, and returns one Agent."
  @spec enable(String.t(), keyword()) :: {:ok, agent_view()} | {:error, term()}
  def enable(id, opts \\ [])

  def enable(id, opts) when is_binary(id) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent enable options") do
      with_runtime_reconciliation(opts, fn ->
        with {:ok, current} <- Store.get(id),
             {:ok, _agent} <- Store.enable(id, command_opts(opts)),
             :ok <- apply_enable_misfire(current, opts) do
          case reconcile_locked(opts) do
            :ok -> get(id, opts)
            {:error, reason} -> {:error, {:agent_enabled_but_not_materialized, id, reason}}
          end
        end
      end)
    end
  end

  def enable(id, _opts) when is_binary(id),
    do: invalid("Agent enable options must be a keyword list")

  def enable(_id, _opts), do: {:error, :agent_not_found}

  @doc "Commits disabled intent, reconciles Runtime, and returns one Agent."
  @spec disable(String.t(), keyword()) :: {:ok, agent_view()} | {:error, term()}
  def disable(id, opts \\ [])

  def disable(id, opts) when is_binary(id) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent disable options") do
      with_runtime_reconciliation(opts, fn ->
        with {:ok, _agent} <- Store.disable(id, command_opts(opts)) do
          case reconcile_locked(opts) do
            :ok -> get(id, opts)
            {:error, reason} -> {:error, {:agent_disabled_but_still_materialized, id, reason}}
          end
        end
      end)
    end
  end

  def disable(id, _opts) when is_binary(id),
    do: invalid("Agent disable options must be a keyword list")

  def disable(_id, _opts), do: {:error, :agent_not_found}

  @doc "Hibernates one enabled Agent without changing its stored intent."
  @spec hibernate(String.t(), keyword()) :: {:ok, agent_view()} | {:error, term()}
  def hibernate(id, opts \\ [])

  def hibernate(id, opts) when is_binary(id) and is_list(opts) do
    lifecycle_command(id, opts, :hibernate)
  end

  def hibernate(id, _opts) when is_binary(id),
    do: invalid("Agent Runtime lifecycle options must be a keyword list")

  def hibernate(_id, _opts), do: {:error, :agent_not_found}

  @doc "Thaws one enabled Agent without changing its stored intent."
  @spec thaw(String.t(), keyword()) :: {:ok, agent_view()} | {:error, term()}
  def thaw(id, opts \\ [])

  def thaw(id, opts) when is_binary(id) and is_list(opts) do
    lifecycle_command(id, opts, :thaw)
  end

  def thaw(id, _opts) when is_binary(id),
    do: invalid("Agent Runtime lifecycle options must be a keyword list")

  def thaw(_id, _opts), do: {:error, :agent_not_found}

  @doc "Archives one disabled Agent and removes its active projection."
  @spec archive(String.t(), keyword()) :: :ok | {:error, term()}
  def archive(id, opts \\ [])

  def archive(id, opts) when is_binary(id) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent archive options") do
      with_runtime_reconciliation(opts, fn ->
        with :ok <- Store.archive(id, command_opts(opts)) do
          case reconcile_locked(opts) do
            :ok -> :ok
            {:error, reason} -> {:error, {:agent_archived_but_still_materialized, id, reason}}
          end
        end
      end)
    end
  end

  def archive(id, _opts) when is_binary(id),
    do: invalid("Agent archive options must be a keyword list")

  def archive(_id, _opts), do: {:error, :agent_not_found}

  @doc "Returns saved permanent deletion progress or its completed tombstone."
  @spec deletion(String.t()) :: {:ok, Deletion.t()} | {:error, term()}
  def deletion(id) when is_binary(id), do: Store.deletion(id)
  def deletion(_id), do: {:error, :agent_deletion_not_found}

  @doc false
  @spec begin_deletion(String.t(), keyword()) :: {:ok, Deletion.t()} | {:error, term()}
  def begin_deletion(id, opts \\ [])

  def begin_deletion(id, opts) when is_binary(id) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent deletion options") do
      with_runtime_reconciliation(opts, fn ->
        with {:ok, deletion} <- Store.begin_deletion(id) do
          continue_deletion_deactivation(deletion, opts)
        end
      end)
    end
  end

  def begin_deletion(id, _opts) when is_binary(id),
    do: invalid("Agent deletion options must be a keyword list")

  def begin_deletion(_id, _opts), do: {:error, :agent_not_found}

  @doc false
  @spec delete_durable_state(String.t(), keyword()) :: {:ok, Deletion.t()} | {:error, term()}
  def delete_durable_state(id, opts \\ [])

  def delete_durable_state(id, opts) when is_binary(id) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent deletion options") do
      with_runtime_reconciliation(opts, fn -> delete_durable_state_locked(id, opts) end)
    end
  end

  def delete_durable_state(id, _opts) when is_binary(id),
    do: invalid("Agent deletion options must be a keyword list")

  def delete_durable_state(_id, _opts), do: {:error, :agent_not_found}

  @doc false
  @spec active_deletion_operation_ids(String.t()) :: {:ok, [String.t()]} | {:error, term()}
  def active_deletion_operation_ids(id), do: Store.active_operation_ids(id)

  @doc false
  @spec complete_deletion(String.t()) :: {:ok, Deletion.t()} | {:error, term()}
  def complete_deletion(id), do: Store.complete_deletion(id)

  @doc "Reconciles the complete stored enabled set with Runtime."
  @spec reconcile(keyword()) :: :ok | {:error, term()}
  def reconcile(opts \\ [])

  def reconcile(opts) when is_list(opts) do
    with :ok <- keyword_options(opts, "Agent reconciliation options") do
      with_runtime_reconciliation(opts, fn -> reconcile_locked(opts) end)
    end
  end

  def reconcile(_opts), do: invalid("Agent reconciliation options must be a keyword list")

  defp reconcile_locked(opts) do
    with {:ok, agents} <- Store.enabled(),
         {:ok, derived} <- derive_enabled(agents),
         {:ok, runtime_inputs} <- traverse(derived, &DerivedAgent.runtime_input/1),
         do: Runtime.reconcile(runtime_inputs, runtime_opts(opts))
  end

  @doc "Rebuilds the current Agent projection from Agent events."
  @spec rebuild_projection() ::
          {:ok, %{agents: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild_projection, do: Store.rebuild()

  @doc false
  @spec storage_contract() :: :ok | {:error, :agent_storage_error}
  def storage_contract, do: Store.transaction_contract()

  @doc "Returns the redacted Agent evidence needed by release audit."
  @spec audit_snapshot() :: {:ok, map()} | {:error, term()}
  def audit_snapshot do
    with {:ok, snapshot} <- Store.audit_snapshot() do
      {:ok,
       %{
         agents: Enum.map(snapshot.agents, &View.audit_agent/1),
         events: snapshot.events,
         replayed: Enum.map(snapshot.replayed, &StoredAgent.canonical/1),
         schema: snapshot.schema
       }}
    end
  end

  @doc "Lists stored Agents with fresh derivations and Runtime observations."
  @spec list(keyword()) :: {:ok, [agent_view()]} | {:error, term()}
  def list(opts \\ []) do
    with :ok <- keyword_options(opts, "Agent list options"),
         {:ok, agents} <- Store.list(),
         {:ok, views} <- traverse(agents, &view(&1, opts)),
         do: {:ok, views}
  end

  @doc "Returns one Agent with a fresh derivation and Runtime observation."
  @spec get(String.t(), keyword()) :: {:ok, agent_view()} | {:error, term()}
  def get(id, opts \\ [])

  def get(id, opts) when is_binary(id) do
    with :ok <- keyword_options(opts, "Agent get options"),
         {:ok, agent} <- Store.get(id),
         do: view(agent, opts)
  end

  def get(_id, _opts), do: {:error, :agent_not_found}

  @doc "Sends one trusted Signal and returns its Reply data or committed Agent state."
  @spec call(String.t(), String.t(), map(), keyword()) ::
          {:ok, call_result()} | {:error, term()}
  def call(id, signal_type, input, opts \\ [])

  def call(id, signal_type, input, opts)
      when is_binary(id) and is_binary(signal_type) and is_map(input) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent call options"),
         {:ok, {runtime_input, signal, definition}} <-
           with_runtime_reconciliation(opts, fn ->
             prepare_call(id, signal_type, input, opts)
           end),
         {:ok, opts} <- put_capability_context(opts, definition) do
      Runtime.dispatch(runtime_input, signal, runtime_opts(opts))
    end
  end

  def call(id, signal_type, input, _opts)
      when is_binary(id) and is_binary(signal_type) and is_map(input),
      do: invalid("Agent call options must be a keyword list")

  def call(_id, _signal_type, _input, _opts),
    do: invalid("Agent call requires string identity, string signal type, and map input")

  @doc "Sends one complete Signal and returns its Reply data or committed Agent state."
  @spec deliver(String.t(), Signal.t(), keyword()) ::
          {:ok, call_result()} | {:error, term()}
  def deliver(id, signal, opts \\ [])

  def deliver(id, %Signal{} = signal, opts) when is_binary(id) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent delivery options"),
         {:ok, {runtime_input, signal, definition}} <-
           with_runtime_reconciliation(opts, fn ->
             prepare_delivery(id, signal, opts)
           end),
         {:ok, opts} <- put_capability_context(opts, definition) do
      Runtime.dispatch(runtime_input, signal, runtime_opts(opts))
    end
  end

  def deliver(id, %Signal{}, _opts) when is_binary(id),
    do: invalid("Agent delivery options must be a keyword list")

  def deliver(_id, _signal, _opts),
    do: invalid("Agent delivery requires a string identity and Signal")

  @doc "Returns process-neutral Jido status for one durable Agent."
  @spec runtime_status(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def runtime_status(id, opts \\ [])

  def runtime_status(id, opts) when is_binary(id) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent Runtime status options") do
      with_runtime_reconciliation(opts, fn ->
        with {:ok, runtime_input} <- operation_runtime_input(id),
             do: Runtime.operation_status(runtime_input, runtime_opts(opts))
      end)
    end
  end

  def runtime_status(id, _opts) when is_binary(id),
    do: invalid("Agent Runtime status options must be a keyword list")

  def runtime_status(_id, _opts), do: {:error, :agent_not_found}

  @doc "Stores and submits one idempotent asynchronous Agent operation."
  @spec submit_operation(String.t(), Signal.t(), String.t(), keyword()) ::
          {:ok, Operation.t()} | {:error, term()}
  def submit_operation(id, signal, idempotency_key, opts \\ [])

  def submit_operation(id, %Signal{} = signal, idempotency_key, opts)
      when is_binary(id) and is_binary(idempotency_key) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent operation submission options") do
      with_runtime_reconciliation(opts, fn ->
        with {:ok, {runtime_input, signal, definition}} <- prepare_delivery(id, signal, opts),
             {:ok, opts} <- put_capability_context(opts, definition),
             {:ok, stored_signal} <- portable_signal(signal) do
          Store.with_operation_command(id, idempotency_key, fn ->
            with {:ok, operation} <-
                   Store.put_operation(id, idempotency_key, stored_signal),
                 do: continue_operation_submission(operation, runtime_input, signal, opts)
          end)
        end
      end)
    end
  end

  def submit_operation(id, %Signal{}, _idempotency_key, _opts) when is_binary(id),
    do: invalid("Agent operation submission requires a string idempotency key and options")

  def submit_operation(_id, _signal, _idempotency_key, _opts),
    do: invalid("Agent operation submission requires an Agent identity and Signal")

  @doc "Returns and reconciles one durable Agent operation."
  @spec get_operation(String.t(), keyword()) :: {:ok, Operation.t()} | {:error, term()}
  def get_operation(operation_id, opts \\ [])

  def get_operation(operation_id, opts) when is_binary(operation_id) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent operation read options") do
      Store.with_operation_command(operation_id, fn ->
        with {:ok, operation} <- Store.get_operation(operation_id),
             do: reconcile_operation_result(operation, opts)
      end)
    end
  end

  def get_operation(operation_id, _opts) when is_binary(operation_id),
    do: invalid("Agent operation read options must be a keyword list")

  def get_operation(_operation_id, _opts), do: {:error, :agent_operation_not_found}

  @doc "Returns one durable Agent operation by its product idempotency identity."
  @spec find_operation(String.t(), String.t()) ::
          {:ok, Operation.t()} | {:error, term()}
  def find_operation(id, idempotency_key)
      when is_binary(id) and is_binary(idempotency_key) do
    Store.find_operation(id, idempotency_key)
  end

  def find_operation(_id, _idempotency_key),
    do: {:error, :agent_operation_not_found}

  @doc "Cancels one submitted Agent operation and reconciles its terminal result."
  @spec cancel_operation(String.t(), keyword()) :: {:ok, Operation.t()} | {:error, term()}
  def cancel_operation(operation_id, opts \\ [])

  def cancel_operation(operation_id, opts) when is_binary(operation_id) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent operation cancellation options") do
      Store.with_operation_command(operation_id, fn ->
        with {:ok, operation} <- Store.get_operation(operation_id),
             do: cancel_stored_operation(operation, opts)
      end)
    end
  end

  def cancel_operation(operation_id, _opts) when is_binary(operation_id),
    do: invalid("Agent operation cancellation options must be a keyword list")

  def cancel_operation(_operation_id, _opts), do: {:error, :agent_operation_not_found}

  @doc "Acknowledges one terminal Agent operation and clears its retained Jido result."
  @spec acknowledge_operation(String.t(), keyword()) ::
          {:ok, Operation.t()} | {:error, term()}
  def acknowledge_operation(operation_id, opts \\ [])

  def acknowledge_operation(operation_id, opts)
      when is_binary(operation_id) and is_list(opts) do
    with :ok <- keyword_options(opts, "Agent operation acknowledgement options") do
      Store.with_operation_command(operation_id, fn ->
        with {:ok, operation} <- Store.get_operation(operation_id),
             {:ok, operation} <- reconcile_operation_result(operation, opts),
             do: acknowledge_stored_operation(operation, opts)
      end)
    end
  end

  def acknowledge_operation(operation_id, _opts) when is_binary(operation_id),
    do: invalid("Agent operation acknowledgement options must be a keyword list")

  def acknowledge_operation(_operation_id, _opts),
    do: {:error, :agent_operation_not_found}

  @doc "Returns durable Agent readiness for delivery and cross-context existence checks."
  @spec agent_status(String.t()) ::
          :ready
          | :disabled
          | :pending
          | :deleting
          | :deleted
          | :not_found
          | {:error, :agent_storage_error}
  def agent_status(id) when is_binary(id) do
    case Store.get(id) do
      {:ok, %StoredAgent{provisioning_status: :pending}} -> :pending
      {:ok, %StoredAgent{definition_status: :reset_pending}} -> :pending
      {:ok, %StoredAgent{definition_status: :ready, enabled: true}} -> :ready
      {:ok, %StoredAgent{definition_status: :ready, enabled: false}} -> :disabled
      {:error, :agent_deleting} -> :deleting
      {:error, :agent_deleted} -> :deleted
      {:error, :agent_not_found} -> :not_found
      {:error, :agent_storage_error} = error -> error
    end
  end

  def agent_status(_id), do: :not_found

  defp provision_agent(%DerivedAgent{} = derived, opts) do
    Store.with_provisioning_command(derived.id, fn ->
      case Store.create(derived, command_opts(opts)) do
        {:ok, stored} -> complete_provisioning(derived, stored, opts)
        {:error, _reason} = error -> error
      end
    end)
  end

  defp complete_provisioning(derived, stored, opts) do
    if stored.provisioning_status == :ready do
      case confirm_runtime_provisioning(derived, opts) do
        :ok -> {:ok, stored}
        {:error, reason} -> {:error, {:agent_durable_state_lost, stored.id, reason}}
      end
    else
      with :ok <- provision_runtime(derived, opts),
           {:ok, provisioned} <- Store.provisioned(derived) do
        {:ok, provisioned}
      else
        {:error, reason} -> provisioning_pending_error(stored.id, reason, opts)
      end
    end
  end

  defp provision_runtime(derived, opts) do
    with {:ok, runtime_input} <- DerivedAgent.runtime_input(derived),
         do: Runtime.provision(runtime_input, runtime_opts(opts))
  end

  defp confirm_runtime_provisioning(derived, opts) do
    with {:ok, runtime_input} <- DerivedAgent.runtime_input(derived),
         do: Runtime.confirm_provisioned(runtime_input, runtime_opts(opts))
  end

  defp provisioning_pending_error(id, reason, opts) do
    with {:ok, pending} <- Store.get(id),
         {:ok, agent} <- view(pending, opts) do
      {:error,
       {:agent_provisioning_pending,
        %{agent: agent, stream_version: pending.stream_version, reason: reason}}}
    else
      {:error, _other_reason} -> {:error, reason}
    end
  end

  defp provision_imports(derived) do
    Enum.reduce_while(derived, :ok, fn agent, :ok ->
      case Store.get(agent.id) do
        {:ok, %StoredAgent{provisioning_status: :ready}} ->
          {:cont, :ok}

        {:ok, %StoredAgent{provisioning_status: :pending}} ->
          case provision_agent(agent, []) do
            {:ok, _stored} -> {:cont, :ok}
            {:error, reason} -> {:halt, {:error, {:agent_import_failed, agent.id, reason}}}
          end

        {:error, :agent_not_found} ->
          {:cont, :ok}

        {:error, reason} ->
          {:halt, {:error, {:agent_import_failed, agent.id, reason}}}
      end
    end)
  end

  defp apply_enable_misfire(%StoredAgent{enabled: true}, _opts), do: :ok

  defp apply_enable_misfire(%StoredAgent{enabled: false, id: id}, opts) do
    policy =
      :jidoka
      |> Application.get_env(Schedules, [])
      |> Keyword.get(:misfire_policy, :fire_once)

    Schedules.apply_misfire(id, policy, Keyword.take(opts, [:now]))
  end

  defp lifecycle_command(id, opts, command) do
    with :ok <- keyword_options(opts, "Agent Runtime lifecycle options") do
      with_runtime_reconciliation(opts, fn ->
        with {:ok, agent} <- Store.get(id),
             :ok <- lifecycle_available(agent),
             {:ok, derived} <- Lowerer.lower(agent),
             {:ok, runtime_input} <- DerivedAgent.runtime_input(derived),
             :ok <- execute_lifecycle(command, runtime_input, runtime_opts(opts)),
             do: get(id, opts)
      end)
    end
  end

  defp prepare_call(id, signal_type, input, opts) do
    with {:ok,
          %StoredAgent{
            provisioning_status: :ready,
            definition_status: :ready,
            enabled: true
          } = agent} <- Store.get(id),
         {:ok, derived} <- Lowerer.lower(agent),
         {:ok, signal} <- call_signal(derived, StoredAgent.document(agent), signal_type, input),
         {:ok, runtime_input} <- DerivedAgent.runtime_input(derived),
         :ok <- Runtime.materialize(runtime_input, runtime_opts(opts)) do
      {:ok, {runtime_input, signal, derived.jido_definition}}
    else
      {:ok, %StoredAgent{definition_status: :reset_pending}} ->
        {:error, :agent_definition_pending}

      {:ok, %StoredAgent{provisioning_status: :pending}} ->
        {:error, :agent_provisioning_pending}

      {:ok, %StoredAgent{enabled: false}} ->
        {:error, :agent_disabled}

      {:error, _reason} = error ->
        error
    end
  end

  defp prepare_delivery(id, %Signal{} = signal, opts) do
    with {:ok,
          %StoredAgent{
            provisioning_status: :ready,
            definition_status: :ready,
            enabled: true
          } = agent} <- Store.get(id),
         {:ok, derived} <- Lowerer.lower(agent),
         {:ok, signal} <- delivery_signal(derived, StoredAgent.document(agent), signal),
         {:ok, runtime_input} <- DerivedAgent.runtime_input(derived),
         :ok <- Runtime.materialize(runtime_input, runtime_opts(opts)) do
      {:ok, {runtime_input, signal, derived.jido_definition}}
    else
      {:ok, %StoredAgent{definition_status: :reset_pending}} ->
        {:error, :agent_definition_pending}

      {:ok, %StoredAgent{provisioning_status: :pending}} ->
        {:error, :agent_provisioning_pending}

      {:ok, %StoredAgent{enabled: false}} ->
        {:error, :agent_disabled}

      {:error, _reason} = error ->
        error
    end
  end

  defp execute_lifecycle(:hibernate, derived, opts), do: Runtime.hibernate(derived, opts)
  defp execute_lifecycle(:thaw, derived, opts), do: Runtime.thaw(derived, opts)

  defp with_definition_command(id, :reset, opts, operation),
    do: Store.with_definition_command(id, opts, operation)

  defp with_definition_command(_id, :preserve, _opts, operation), do: operation.()

  defp lifecycle_available(%StoredAgent{definition_status: :reset_pending}),
    do: {:error, :agent_definition_pending}

  defp lifecycle_available(%StoredAgent{provisioning_status: :pending}),
    do: {:error, :agent_provisioning_pending}

  defp lifecycle_available(%StoredAgent{enabled: false}),
    do: {:error, :agent_must_be_enabled}

  defp lifecycle_available(%StoredAgent{enabled: true, definition_status: :ready}), do: :ok

  defp call_signal(
         %DerivedAgent{jido_definition: definition},
         %{"version" => 1},
         signal_type,
         input
       ) do
    with {:ok, input} <- Capabilities.normalize_agent_input(definition, signal_type, input),
         do: Signal.new(signal_type, input, source: definition.signal_source)
  end

  defp call_signal(_derived, _document, _signal_type, _input),
    do: invalid("Stored Agent definition is invalid")

  defp delivery_signal(
         %DerivedAgent{jido_definition: definition},
         %{"version" => 1},
         %Signal{} = signal
       ) do
    with {:ok, input} <-
           Capabilities.normalize_agent_input(definition, signal.type, signal.data) do
      {:ok, %{signal | data: input, data_present?: true}}
    end
  end

  defp delivery_signal(_derived, _document, _signal),
    do: invalid("Stored Agent definition is invalid")

  defp continue_operation_submission(
         %Operation{state: state} = operation,
         _runtime_input,
         _signal,
         _opts
       )
       when state in [:terminal, :acknowledged],
       do: {:ok, operation}

  defp continue_operation_submission(operation, runtime_input, signal, opts) do
    case Runtime.operation_result(runtime_input, operation.id, runtime_opts(opts)) do
      {:ok, result} ->
        Store.complete_operation(operation.id, result)

      {:error, :not_found} ->
        submit_missing_operation(operation, runtime_input, signal, opts)

      {:error, _reason} = error ->
        error
    end
  end

  defp submit_missing_operation(
         %Operation{state: :submitted} = operation,
         _input,
         _signal,
         _opts
       ),
       do: {:ok, operation}

  defp submit_missing_operation(
         %Operation{state: :pending} = operation,
         runtime_input,
         signal,
         opts
       ) do
    case Runtime.operation_status(runtime_input, runtime_opts(opts)) do
      {:ok, %{"active_turn_id" => turn_id}} when turn_id == operation.id ->
        Store.operation_submitted(operation.id)

      {:ok, _status} ->
        submit_new_operation(operation, runtime_input, signal, opts)

      {:error, _reason} = error ->
        error
    end
  end

  defp submit_new_operation(operation, runtime_input, signal, opts) do
    case Runtime.submit_operation(runtime_input, signal, operation.id, runtime_opts(opts)) do
      {:ok, turn_id} when turn_id == operation.id ->
        Store.operation_submitted(operation.id)

      {:error, _reason} = submission_error ->
        case Runtime.operation_result(runtime_input, operation.id, runtime_opts(opts)) do
          {:ok, result} -> Store.complete_operation(operation.id, result)
          {:error, :not_found} -> submission_error
          {:error, _reason} = result_error -> result_error
        end
    end
  end

  defp reconcile_operation_result(%Operation{state: state} = operation, _opts)
       when state in [:terminal, :acknowledged],
       do: {:ok, operation}

  defp reconcile_operation_result(%Operation{} = operation, opts) do
    with {:ok, runtime_input} <- operation_runtime_input(operation.agent_id) do
      case Runtime.operation_result(runtime_input, operation.id, runtime_opts(opts)) do
        {:ok, result} -> Store.complete_operation(operation.id, result)
        {:error, :not_found} -> {:ok, operation}
        {:error, _reason} = error -> error
      end
    end
  end

  defp cancel_stored_operation(%Operation{state: state} = operation, _opts)
       when state in [:terminal, :acknowledged],
       do: {:ok, operation}

  defp cancel_stored_operation(%Operation{state: :pending} = operation, opts) do
    with {:ok, runtime_input} <- operation_runtime_input(operation.agent_id) do
      case Runtime.operation_result(runtime_input, operation.id, runtime_opts(opts)) do
        {:ok, result} ->
          with {:ok, terminal} <- Store.complete_operation(operation.id, result),
               do: cancel_stored_operation(terminal, opts)

        {:error, :not_found} ->
          cancel_pending_operation(operation, runtime_input, opts)

        {:error, _reason} = error ->
          error
      end
    end
  end

  defp cancel_stored_operation(%Operation{state: :submitted} = operation, opts) do
    with {:ok, runtime_input} <- operation_runtime_input(operation.agent_id),
         :ok <- Runtime.cancel_operation(runtime_input, operation.id, runtime_opts(opts)),
         do: reconcile_operation_result(operation, opts)
  end

  defp cancel_pending_operation(operation, runtime_input, opts) do
    case Runtime.operation_status(runtime_input, runtime_opts(opts)) do
      {:ok, %{"active_turn_id" => turn_id}} when turn_id == operation.id ->
        with {:ok, submitted} <- Store.operation_submitted(operation.id),
             do: cancel_stored_operation(submitted, opts)

      {:ok, _status} ->
        {:error, :agent_operation_not_submitted}

      {:error, _reason} = error ->
        error
    end
  end

  defp acknowledge_stored_operation(%Operation{state: :acknowledged} = operation, _opts),
    do: {:ok, operation}

  defp acknowledge_stored_operation(%Operation{state: :terminal} = operation, opts) do
    with {:ok, runtime_input} <- operation_runtime_input(operation.agent_id),
         :ok <-
           Runtime.acknowledge_operation_result(runtime_input, operation.id, runtime_opts(opts)),
         do: Store.acknowledge_operation(operation.id)
  end

  defp acknowledge_stored_operation(%Operation{}, _opts),
    do: {:error, :agent_operation_not_terminal}

  defp operation_runtime_input(id) do
    with {:ok, stored} <- Store.get_for_deletion(id),
         {:ok, derived} <- Lowerer.lower(stored),
         do: DerivedAgent.runtime_input(derived)
  end

  defp continue_deletion_deactivation(%Deletion{state: :blocking} = deletion, opts) do
    with :ok <- reconcile_locked(opts), do: Store.mark_deletion_inactive(deletion.agent_id)
  end

  defp continue_deletion_deactivation(%Deletion{} = deletion, _opts), do: {:ok, deletion}

  defp delete_durable_state_locked(id, opts) do
    with {:ok, deletion} <- Store.deletion(id) do
      case deletion.state do
        :inactive ->
          with {:ok, stored} <- Store.get_for_deletion(id),
               {:ok, derived} <- Lowerer.lower(stored),
               {:ok, runtime_input} <- DerivedAgent.runtime_input(derived),
               :ok <- Runtime.delete(runtime_input, runtime_opts(opts)),
               do: Store.mark_runtime_deleted(id)

        state when state in [:runtime_deleted, :completed] ->
          {:ok, deletion}

        :blocking ->
          {:error, :agent_deletion_not_inactive}
      end
    end
  end

  defp portable_signal(%Signal{} = signal) do
    with {:ok, encoded} <- Jason.encode(SignalCodec.to_map(signal)),
         {:ok, decoded} <- Jason.decode(encoded) do
      {:ok, decoded}
    else
      {:error, _reason} -> invalid("Agent operation Signal must be JSON-safe")
    end
  end

  defp matching_identity(id, id), do: :ok
  defp matching_identity(_expected, _actual), do: {:error, :agent_identity_mismatch}

  defp revise_definition(
         %StoredAgent{definition_status: :reset_pending} = current,
         candidate,
         state_policy,
         opts
       ) do
    with :ok <- required_expected_stream_version(current, opts),
         {:ok, pending} <-
           Store.revise(candidate, revision_opts(opts, state_policy)),
         {:ok, source} <- pending_source(pending) do
      complete_reset(source, candidate, pending, opts)
    end
  end

  defp revise_definition(%StoredAgent{} = current, candidate, state_policy, opts) do
    current_document = StoredAgent.document(current)

    with :ok <- expected_stream_version(current, opts),
         :ok <- agent_disabled(current) do
      opts = Keyword.put_new(opts, :expected_stream_version, current.stream_version)

      cond do
        current_document == candidate.document ->
          with {:ok, agent} <-
                 Store.revise(candidate, revision_opts(opts, state_policy)) do
            view(agent, opts)
          end

        state_policy == :preserve ->
          with {:ok, source} <- Lowerer.lower(current),
               :ok <- prepare_runtime_definition(source, candidate, :preserve, opts),
               {:ok, agent} <-
                 Store.revise(candidate, revision_opts(opts, :preserve)) do
            view(agent, opts)
          end

        state_policy == :reset ->
          with {:ok, source} <- Lowerer.lower(current),
               {:ok, pending} <- Store.revise(candidate, revision_opts(opts, :reset)) do
            complete_reset(source, candidate, pending, opts)
          end
      end
    end
  end

  defp restore_definition(
         %StoredAgent{definition_status: :reset_pending} = current,
         definition_version,
         restored,
         state_policy,
         opts
       ) do
    with :ok <- required_expected_stream_version(current, opts),
         {:ok, pending} <-
           Store.restore(
             restored.id,
             definition_version,
             restored,
             restore_opts(opts, state_policy, definition_version)
           ),
         {:ok, source} <- pending_source(pending) do
      complete_reset(source, restored, pending, opts)
    end
  end

  defp restore_definition(current, definition_version, restored, state_policy, opts) do
    with :ok <- agent_disabled(current) do
      opts = Keyword.put_new(opts, :expected_stream_version, current.stream_version)

      cond do
        definition_version == current.definition_version ->
          with {:ok, agent} <-
                 Store.restore(
                   restored.id,
                   definition_version,
                   restored,
                   restore_opts(opts, state_policy, definition_version)
                 ) do
            view(agent, opts)
          end

        state_policy == :preserve ->
          with {:ok, source} <- Lowerer.lower(current),
               :ok <- prepare_runtime_definition(source, restored, :preserve, opts),
               {:ok, agent} <-
                 Store.restore(
                   restored.id,
                   definition_version,
                   restored,
                   restore_opts(opts, :preserve, definition_version)
                 ) do
            view(agent, opts)
          end

        state_policy == :reset ->
          with {:ok, source} <- Lowerer.lower(current),
               {:ok, pending} <-
                 Store.restore(
                   restored.id,
                   definition_version,
                   restored,
                   restore_opts(opts, :reset, definition_version)
                 ) do
            complete_reset(source, restored, pending, opts)
          end
      end
    end
  end

  defp complete_reset(source, candidate, pending, opts) do
    with :ok <- prepare_runtime_definition(source, candidate, :reset, opts),
         :ok <-
           ScheduleDispatcher.reconcile_definition(
             candidate,
             Keyword.get(opts, :jido, Jidoka.Jido)
           ),
         {:ok, prepared} <- complete_pending_definition(pending, opts) do
      view(prepared, opts)
    else
      {:error, reason} -> reset_pending_error(pending.id, reason, opts)
    end
  end

  defp complete_pending_definition(pending, opts) do
    completion_opts =
      opts
      |> command_opts()
      |> Keyword.put(:expected_stream_version, pending.stream_version)

    case Store.definition_prepared(pending.id, pending.definition_version, completion_opts) do
      {:ok, prepared} ->
        {:ok, prepared}

      {:error, reason} ->
        case Store.get(pending.id) do
          {:ok,
           %StoredAgent{
             definition_version: definition_version,
             definition_status: :ready
           } = prepared}
          when definition_version == pending.definition_version ->
            {:ok, prepared}

          _other ->
            {:error, reason}
        end
    end
  end

  defp pending_source(%StoredAgent{definition_version: definition_version} = pending)
       when definition_version > 1 do
    with {:ok, history} <- Store.definition_history(pending.id),
         %{document: document} <-
           Enum.find(history, &(&1.definition_version == definition_version - 1)),
         {:ok, source} <- Lowerer.lower(document, activation: pending.activation) do
      {:ok, source}
    else
      nil -> {:error, :agent_definition_source_missing}
      {:error, _reason} = error -> error
    end
  end

  defp reset_pending_error(id, reason, opts) do
    with {:ok, pending} <- Store.get(id),
         {:ok, agent} <- view(pending, opts) do
      {:error,
       {:agent_definition_reset_pending,
        %{agent: agent, stream_version: pending.stream_version, reason: reason}}}
    end
  end

  defp agent_disabled(%StoredAgent{enabled: false}), do: :ok
  defp agent_disabled(%StoredAgent{}), do: {:error, :agent_must_be_disabled}

  defp expected_stream_version(current, opts) do
    case Keyword.fetch(opts, :expected_stream_version) do
      :error ->
        :ok

      {:ok, expected} when expected == current.stream_version ->
        :ok

      {:ok, expected} ->
        {:error, {:agent_stream_version_conflict, current.id, expected, current.stream_version}}
    end
  end

  defp required_expected_stream_version(%StoredAgent{} = current, opts),
    do: required_expected_stream_version(current.id, current.stream_version, opts)

  defp required_expected_stream_version(id, current, opts) do
    case Keyword.fetch(opts, :expected_stream_version) do
      {:ok, ^current} -> :ok
      {:ok, expected} -> {:error, {:agent_stream_version_conflict, id, expected, current}}
      :error -> {:error, {:agent_stream_version_required, id, current}}
    end
  end

  defp view(%StoredAgent{} = agent, opts) do
    View.new(agent, opts)
  end

  defp lower_documents(documents) do
    traverse(documents, fn document ->
      case Lowerer.lower(document) do
        {:ok, agent} -> {:ok, agent}
        {:error, reason} -> {:error, {:invalid_agent_document, document_id(document), reason}}
      end
    end)
  end

  defp unique_derived_ids(derived) do
    duplicates =
      derived
      |> Enum.frequencies_by(& &1.id)
      |> Enum.filter(fn {_id, count} -> count > 1 end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    if duplicates == [], do: :ok, else: {:error, {:duplicate_agent_ids, duplicates}}
  end

  defp document_id(document) when is_map(document), do: document["id"]
  defp document_id(_document), do: nil

  defp derive_enabled(agents) do
    traverse(agents, fn agent ->
      case Lowerer.lower(agent) do
        {:ok, value} -> {:ok, value}
        {:error, reason} -> {:error, {:invalid_agent_projection, agent.id, reason}}
      end
    end)
  end

  defp prepare_runtime_definition(source, candidate, policy, opts) do
    with {:ok, source_input} <- DerivedAgent.runtime_input(source),
         {:ok, candidate_input} <- DerivedAgent.runtime_input(candidate) do
      Runtime.prepare_definition(source_input, candidate_input, policy, runtime_opts(opts))
    end
  end

  defp runtime_opts(opts),
    do: Keyword.take(opts, [:jido, :timeout, :on_step, :context])

  defp put_capability_context(opts, definition) do
    context = Keyword.get(opts, :context, %{})

    with true <- is_map(context) and not is_struct(context),
         {:ok, context} <- Capabilities.put_agent_tool_sources(context, definition) do
      {:ok, Keyword.put(opts, :context, context)}
    else
      false -> invalid("Agent call context must be a map")
      {:error, _reason} = error -> error
    end
  end

  defp with_runtime_reconciliation(opts, operation) do
    jido = Keyword.get(opts, :jido, Jidoka.Jido)

    :global.trans(
      {{__MODULE__, :runtime_reconciliation, jido}, self()},
      operation
    )
  end

  defp command_opts(opts), do: Keyword.take(opts, [:expected_stream_version])

  defp revision_opts(opts, state_policy) do
    opts
    |> command_opts()
    |> Keyword.put(:state_policy, state_policy)
  end

  defp restore_opts(opts, state_policy, definition_version) do
    opts
    |> revision_opts(state_policy)
    |> Keyword.put(:restored_from_definition_version, definition_version)
  end

  defp state_policy(opts) do
    case Keyword.get(opts, :state_policy, :preserve) do
      policy when policy in [:preserve, :reset] -> {:ok, policy}
      policy -> {:error, {:unsupported_agent_state_policy, policy}}
    end
  end

  defp definition_options(opts, subject) do
    with :ok <- keyword_options(opts, subject) do
      if Keyword.has_key?(opts, :activation) do
        invalid("#{subject} cannot change Agent activation")
      else
        :ok
      end
    end
  end

  defp keyword_options(opts, subject) do
    if Keyword.keyword?(opts), do: :ok, else: invalid("#{subject} must be a keyword list")
  end

  defp traverse(values, function), do: traverse(values, function, [])
  defp traverse([], _function, results), do: {:ok, Enum.reverse(results)}

  defp traverse([value | values], function, results) do
    case function.(value) do
      {:ok, result} -> traverse(values, function, [result | results])
      {:error, _reason} = error -> error
    end
  end

  defp traverse(_values, _function, _results), do: invalid("Expected a proper list")

  defp invalid(message, details \\ %{}) do
    {:error,
     Jido.Error.validation_error(message,
       kind: :input,
       subject: __MODULE__,
       details: details
     )}
  end
end
