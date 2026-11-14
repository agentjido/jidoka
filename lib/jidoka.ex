defmodule Jidoka do
  use Boundary,
    deps: [],
    exports: [
      Accounts,
      Accounts.Scope,
      Accounts.Token,
      Accounts.User,
      Agents,
      Agents.Deletion,
      Agents.Operation,
      Agents.ScheduleCoordinator,
      Authentication,
      Capabilities,
      Capabilities.Catalog,
      Capabilities.Manifest,
      Chat,
      Chat.RecoveryCoordinator,
      Inference,
      Inference.Assessment,
      Ingress,
      Ingress.DeliveryCoordinator,
      Jido,
      Onboarding,
      Onboarding.Access,
      Onboarding.GuideAgent,
      Onboarding.ScanResult,
      Onboarding.Snapshot,
      Release,
      Repo.Postgres,
      Repo.Sqlite,
      Runtime,
      Runs,
      Runs.Approval,
      Runs.RecoveryCoordinator,
      Runs.Run,
      Sessions,
      Sessions.RecoveryCoordinator,
      Sessions.Session,
      Settings,
      Startup,
      Storage,
      Storage.Resource,
      System,
      Vault,
      Workspaces,
      Workspaces.Handle
    ]

  @moduledoc """
  The public API for the Jidoka Agent server.
  """

  @doc "Creates one disabled data-defined Agent."
  @spec create_agent(map(), keyword()) :: {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  defdelegate create_agent(attrs, opts \\ []), to: Jidoka.Agents, as: :create

  @doc "Creates and enables one data-defined Agent."
  @spec create_and_enable_agent(map(), keyword()) ::
          {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  defdelegate create_and_enable_agent(attrs, opts \\ []),
    to: Jidoka.Agents,
    as: :create_and_enable

  @doc "Revises one disabled Agent definition."
  @spec revise_agent(String.t(), map(), keyword()) ::
          {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  defdelegate revise_agent(identity, attrs, opts \\ []), to: Jidoka.Agents, as: :revise

  @doc "Returns accepted canonical definition versions for one Agent."
  @spec agent_definition_history(String.t()) ::
          {:ok, [Jidoka.Agents.definition_history_entry()]} | {:error, term()}
  defdelegate agent_definition_history(identity), to: Jidoka.Agents, as: :definition_history

  @doc "Returns durable Agent events in stream order."
  @spec agent_event_history(String.t()) ::
          {:ok, [Jidoka.Agents.event_history_entry()]} | {:error, term()}
  defdelegate agent_event_history(identity), to: Jidoka.Agents, as: :event_history

  @doc "Restores one historical Agent definition as a new head version."
  @spec restore_agent(String.t(), pos_integer(), keyword()) ::
          {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  defdelegate restore_agent(identity, definition_version, opts \\ []),
    to: Jidoka.Agents,
    as: :restore

  @doc "Changes activation for one disabled Agent with a ready definition."
  @spec set_agent_activation(String.t(), :eager | :lazy, keyword()) ::
          {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  defdelegate set_agent_activation(identity, activation, opts \\ []),
    to: Jidoka.Agents,
    as: :set_activation

  @doc "Enables one Agent and reconciles Runtime."
  @spec enable_agent(String.t(), keyword()) ::
          {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  defdelegate enable_agent(identity, opts \\ []), to: Jidoka.Agents, as: :enable

  @doc "Disables one Agent and reconciles Runtime."
  @spec disable_agent(String.t(), keyword()) ::
          {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  defdelegate disable_agent(identity, opts \\ []), to: Jidoka.Agents, as: :disable

  @doc "Hibernates one enabled Agent without changing stored intent."
  @spec hibernate_agent(String.t(), keyword()) ::
          {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  defdelegate hibernate_agent(identity, opts \\ []), to: Jidoka.Agents, as: :hibernate

  @doc "Thaws one enabled Agent without changing stored intent."
  @spec thaw_agent(String.t(), keyword()) ::
          {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  defdelegate thaw_agent(identity, opts \\ []), to: Jidoka.Agents, as: :thaw

  @doc "Archives one disabled Agent."
  @spec archive_agent(String.t(), keyword()) :: :ok | {:error, term()}
  defdelegate archive_agent(identity, opts \\ []), to: Jidoka.Agents, as: :archive

  @doc "Permanently deletes one Agent and retains its product tombstone."
  @spec delete_agent(String.t(), keyword()) ::
          {:ok, Jidoka.Agents.Deletion.t()} | {:error, term()}
  def delete_agent(identity, opts \\ [])

  def delete_agent(identity, opts) when is_binary(identity) and is_list(opts) do
    with :ok <- deletion_options(opts) do
      :global.trans({{__MODULE__, :delete_agent, identity}, self()}, fn ->
        delete_agent_locked(identity, opts)
      end)
    end
  end

  def delete_agent(identity, _opts) when is_binary(identity),
    do: {:error, :invalid_agent_deletion_options}

  def delete_agent(_identity, _opts), do: {:error, :agent_not_found}

  @doc "Returns permanent deletion progress or the completed Agent tombstone."
  @spec get_agent_deletion(String.t()) ::
          {:ok, Jidoka.Agents.Deletion.t()} | {:error, term()}
  defdelegate get_agent_deletion(identity), to: Jidoka.Agents, as: :deletion

  @doc "Lists the stored Agent definitions and current pool observations."
  @spec list_agents(keyword()) :: {:ok, [Jidoka.Agents.agent_view()]} | {:error, term()}
  defdelegate list_agents(opts \\ []), to: Jidoka.Agents, as: :list

  @doc "Returns one stored Agent and its current pool observation."
  @spec get_agent(String.t(), keyword()) ::
          {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  defdelegate get_agent(identity, opts \\ []), to: Jidoka.Agents, as: :get

  defp delete_agent_locked(identity, opts) do
    with {:ok, deletion} <- Jidoka.Agents.begin_deletion(identity, opts),
         :ok <- deletion_step(opts, :after_agent_inactive, identity),
         {:ok, deletion} <- continue_agent_deletion(deletion, opts) do
      {:ok, deletion}
    end
  end

  defp continue_agent_deletion(%Jidoka.Agents.Deletion{state: :completed} = deletion, _opts),
    do: {:ok, deletion}

  defp continue_agent_deletion(%Jidoka.Agents.Deletion{state: :runtime_deleted} = deletion, opts),
    do: cleanup_deleted_agent(deletion, opts)

  defp continue_agent_deletion(%Jidoka.Agents.Deletion{state: :inactive} = deletion, opts) do
    with {:ok, outstanding} <- deletion_outstanding_work(deletion.agent_id),
         :ok <- deletion_ready(deletion.agent_id, outstanding),
         {:ok, deletion} <- Jidoka.Agents.delete_durable_state(deletion.agent_id, opts),
         :ok <- deletion_step(opts, :after_runtime_delete, deletion.agent_id),
         do: cleanup_deleted_agent(deletion, opts)
  end

  defp continue_agent_deletion(%Jidoka.Agents.Deletion{} = deletion, _opts),
    do: {:error, {:agent_deletion_pending, deletion.agent_id, %{state: deletion.state}}}

  defp deletion_outstanding_work(agent_id) do
    with {:ok, inbox} <- Jidoka.Ingress.prepare_agent_deletion(agent_id),
         {:ok, operations} <- Jidoka.Agents.active_deletion_operation_ids(agent_id),
         {:ok, runs} <- Jidoka.Runs.active_agent_run_ids(agent_id) do
      {:ok,
       %{
         inbox_item_id: inbox.current_item_id,
         operation_ids: operations,
         run_ids: runs
       }}
    end
  end

  defp deletion_ready(agent_id, outstanding) do
    if is_nil(outstanding.inbox_item_id) and outstanding.operation_ids == [] and
         outstanding.run_ids == [] do
      :ok
    else
      {:error, {:agent_deletion_pending, agent_id, outstanding}}
    end
  end

  defp cleanup_deleted_agent(deletion, opts) do
    id = deletion.agent_id

    with :ok <- Jidoka.Ingress.delete_agent_records(id),
         :ok <- deletion_step(opts, :after_inbox_cleanup, id),
         :ok <- Jidoka.Chat.delete_agent_records(id),
         :ok <- deletion_step(opts, :after_chat_cleanup, id),
         :ok <- Jidoka.Sessions.delete_agent_records(id),
         :ok <- deletion_step(opts, :after_session_cleanup, id),
         :ok <- Jidoka.Runs.delete_agent_records(id),
         :ok <- deletion_step(opts, :after_run_cleanup, id),
         {:ok, completed} <- Jidoka.Agents.complete_deletion(id),
         :ok <- deletion_step(opts, :after_product_cleanup, id) do
      {:ok, completed}
    end
  end

  defp deletion_options(opts) do
    allowed = [:context, :jido, :on_step, :timeout]

    cond do
      not Keyword.keyword?(opts) -> {:error, :invalid_agent_deletion_options}
      Keyword.keys(opts) -- allowed != [] -> {:error, :invalid_agent_deletion_options}
      true -> :ok
    end
  end

  defp deletion_step(opts, step, id) do
    case Keyword.get(opts, :on_step) do
      nil -> :ok
      callback when is_function(callback, 2) -> callback.(step, id)
      _callback -> {:error, :invalid_agent_deletion_options}
    end
  end

  @doc "Lists Agent Definitions in the capability Catalog."
  @spec agent_definitions() :: [map()]
  defdelegate agent_definitions(), to: Jidoka.Capabilities

  @doc "Builds one Agent document from a Catalog Agent Definition."
  @spec instantiate_agent(String.t(), map() | keyword()) :: {:ok, map()} | {:error, term()}
  defdelegate instantiate_agent(definition_id, attrs), to: Jidoka.Agents, as: :instantiate

  @doc "Returns trusted choices for the basic bot builder."
  @spec bot_builder_options() :: map()
  defdelegate bot_builder_options(), to: Jidoka.Agents

  @doc "Validates and saves one catalog-backed bot."
  @spec create_bot(map()) :: {:ok, Jidoka.Agents.agent_view()} | {:error, map()}
  defdelegate create_bot(params), to: Jidoka.Agents

  @doc "Starts or returns one idempotent durable background run."
  @spec start_background_run(
          String.t(),
          Jidoka.Runs.Run.workflow_kind(),
          map(),
          String.t(),
          keyword()
        ) ::
          {:ok, Jidoka.Runs.Run.t()} | {:error, term()}
  defdelegate start_background_run(agent_id, workflow_kind, input, idempotency_key, opts \\ []),
    to: Jidoka.Runs,
    as: :start

  @doc "Returns and reconciles one durable background run."
  @spec get_background_run(String.t(), keyword()) ::
          {:ok, Jidoka.Runs.Run.t()} | {:error, term()}
  defdelegate get_background_run(run_id, opts \\ []), to: Jidoka.Runs, as: :get

  @doc "Returns one background run by its product idempotency identity."
  @spec find_background_run(String.t(), String.t()) ::
          {:ok, Jidoka.Runs.Run.t()} | {:error, term()}
  defdelegate find_background_run(agent_id, idempotency_key), to: Jidoka.Runs, as: :find

  @doc "Returns the saved human approval state for one background run."
  @spec get_background_run_approval(String.t()) ::
          {:ok, Jidoka.Runs.Approval.t()} | {:error, term()}
  defdelegate get_background_run_approval(run_id), to: Jidoka.Runs, as: :get_approval

  @doc "Saves one human decision, then signals the matching durable wait."
  @spec decide_background_run(
          String.t(),
          Jidoka.Runs.Approval.decision(),
          String.t(),
          map(),
          keyword()
        ) ::
          {:ok, %{run: Jidoka.Runs.Run.t(), approval: Jidoka.Runs.Approval.t()}}
          | {:error, term()}
  defdelegate decide_background_run(run_id, decision, decision_key, decision_data, opts \\ []),
    to: Jidoka.Runs,
    as: :decide

  @doc "Lists all capabilities known to the system."
  @spec capabilities() :: [map()]
  defdelegate capabilities(), to: Jidoka.Capabilities, as: :library

  @doc "Returns one trusted capability manifest by exact or latest reference."
  @spec capability(term()) :: {:ok, map()} | {:error, term()}
  defdelegate capability(reference), to: Jidoka.Capabilities, as: :describe_capability

  @doc "Returns current readiness for one trusted capability."
  @spec capability_readiness(term()) :: {:ok, map()} | {:error, term()}
  defdelegate capability_readiness(reference), to: Jidoka.Capabilities

  @doc "Returns the Actions that product Agent definitions can select."
  @spec actions() :: [map()]
  defdelegate actions(), to: Jidoka.Capabilities, as: :entries

  @doc "Runs one Action against supplied in-memory state for workbench testing."
  @spec test_action(Jidoka.Capabilities.Actions.action_reference(), map(), map()) ::
          {:ok, map()} | {:error, term()}
  defdelegate test_action(reference, input, state), to: Jidoka.Capabilities, as: :test_run

  @doc "Returns read-only Agent pool, storage, and projection health."
  @spec system_health() :: map()
  defdelegate system_health(), to: Jidoka.System, as: :health

  @doc "Returns the Jidoka Agent pool status."
  @spec status(keyword()) :: map() | {:error, term()}
  defdelegate status(opts \\ []), to: Jidoka.Runtime

  @doc "Sends one Signal and returns Reply data or committed Agent state as a map."
  @spec call(String.t(), String.t(), map(), keyword()) ::
          {:ok, Jidoka.Agents.call_result()} | {:error, term()}
  defdelegate call(identity, signal_type, input, opts \\ []), to: Jidoka.Agents

  @doc "Sends one complete Signal and returns Reply data or committed Agent state as a map."
  @spec deliver(String.t(), Jido.Signal.t(), keyword()) ::
          {:ok, Jidoka.Agents.call_result()} | {:error, term()}
  defdelegate deliver(identity, signal, opts \\ []), to: Jidoka.Agents

  @doc "Returns process-neutral Jido status for one durable Agent."
  @spec agent_runtime_status(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  defdelegate agent_runtime_status(identity, opts \\ []),
    to: Jidoka.Agents,
    as: :runtime_status

  @doc "Stores and submits one idempotent asynchronous Agent operation."
  @spec submit_agent_operation(String.t(), Jido.Signal.t(), String.t(), keyword()) ::
          {:ok, Jidoka.Agents.Operation.t()} | {:error, term()}
  defdelegate submit_agent_operation(identity, signal, idempotency_key, opts \\ []),
    to: Jidoka.Agents,
    as: :submit_operation

  @doc "Returns and reconciles one durable Agent operation."
  @spec get_agent_operation(String.t(), keyword()) ::
          {:ok, Jidoka.Agents.Operation.t()} | {:error, term()}
  defdelegate get_agent_operation(operation_id, opts \\ []),
    to: Jidoka.Agents,
    as: :get_operation

  @doc "Returns one durable Agent operation by its product idempotency identity."
  @spec find_agent_operation(String.t(), String.t()) ::
          {:ok, Jidoka.Agents.Operation.t()} | {:error, term()}
  defdelegate find_agent_operation(identity, idempotency_key),
    to: Jidoka.Agents,
    as: :find_operation

  @doc "Cancels one submitted Agent operation."
  @spec cancel_agent_operation(String.t(), keyword()) ::
          {:ok, Jidoka.Agents.Operation.t()} | {:error, term()}
  defdelegate cancel_agent_operation(operation_id, opts \\ []),
    to: Jidoka.Agents,
    as: :cancel_operation

  @doc "Acknowledges one terminal Agent operation and clears its retained Jido result."
  @spec acknowledge_agent_operation(String.t(), keyword()) ::
          {:ok, Jidoka.Agents.Operation.t()} | {:error, term()}
  defdelegate acknowledge_agent_operation(operation_id, opts \\ []),
    to: Jidoka.Agents,
    as: :acknowledge_operation

  @doc "Stores one complete Signal in an Agent Inbox."
  @spec put_inbox_signal(String.t(), Jido.Signal.t() | map(), keyword()) ::
          {:ok, {:created | :duplicate, map()}} | {:error, term()}
  defdelegate put_inbox_signal(agent_id, signal, opts \\ []),
    to: Jidoka.Ingress,
    as: :put

  @doc "Returns one Agent Inbox."
  @spec get_inbox(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate get_inbox(agent_id), to: Jidoka.Ingress, as: :get

  @doc "Lists recent items for one Agent Inbox."
  @spec list_inbox_items(String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  defdelegate list_inbox_items(agent_id, opts \\ []),
    to: Jidoka.Ingress,
    as: :list

  @doc "Returns one Inbox item with its complete Signal envelope."
  @spec get_inbox_item(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate get_inbox_item(item_id), to: Jidoka.Ingress, as: :get_item

  @doc "Pauses consumption for one Agent Inbox."
  @spec pause_inbox(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate pause_inbox(agent_id), to: Jidoka.Ingress, as: :pause

  @doc "Resumes consumption for one Agent Inbox."
  @spec resume_inbox(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate resume_inbox(agent_id), to: Jidoka.Ingress, as: :resume

  @doc "Retries one terminal Inbox item."
  @spec retry_inbox_item(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate retry_inbox_item(item_id), to: Jidoka.Ingress, as: :retry

  @doc "Discards one Inbox item that is not being processed."
  @spec discard_inbox_item(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate discard_inbox_item(item_id), to: Jidoka.Ingress, as: :discard

  @doc "Rotates the bearer token for external Agent Inbox ingress."
  @spec rotate_inbox_token(String.t()) ::
          {:ok, %{token: String.t(), token_prefix: String.t()}} | {:error, term()}
  defdelegate rotate_inbox_token(agent_id), to: Jidoka.Ingress, as: :rotate_token

  @doc "Creates one durable AI Session for an Agent."
  @spec create_session(String.t(), map() | keyword()) :: {:ok, map()} | {:error, term()}
  defdelegate create_session(agent_id, attrs \\ %{}), to: Jidoka.Sessions, as: :create

  @doc "Lists one bounded page of an Agent's durable AI Sessions."
  @spec list_sessions(String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  defdelegate list_sessions(agent_id, opts \\ []), to: Jidoka.Sessions, as: :list

  @doc "Lists one bounded page of durable AI Session summaries without Messages."
  @spec list_session_summaries(String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  defdelegate list_session_summaries(agent_id, opts \\ []),
    to: Jidoka.Sessions,
    as: :list_summaries

  @doc "Returns one durable AI Session and its ordered Messages."
  @spec get_session(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate get_session(session_id), to: Jidoka.Sessions, as: :get

  @doc "Closes one durable AI Session."
  @spec close_session(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate close_session(session_id), to: Jidoka.Sessions, as: :close

  @doc "Sends one Message through a selected durable AI Session."
  @spec send_message(String.t(), String.t(), keyword()) :: term() | {:error, term()}
  defdelegate send_message(session_id, input, opts \\ []), to: Jidoka.Sessions

  @doc "Creates one durable chat room for one human and one or more Agents."
  defdelegate create_chat_room(owner, agent_ids, attrs \\ %{}, opts \\ []),
    to: Jidoka.Chat,
    as: :create_room

  @doc "Returns one owned chat room."
  defdelegate get_chat_room(owner, room_id), to: Jidoka.Chat, as: :get_room

  @doc "Returns the ordered shared transcript for one owned chat room."
  defdelegate list_chat_messages(owner, room_id, opts \\ []),
    to: Jidoka.Chat,
    as: :list_messages

  @doc "Posts one human message and runs the selected room Agents."
  defdelegate post_chat_message(owner, room_id, post, opts \\ []),
    to: Jidoka.Chat,
    as: :post_message

  @doc "Rebuilds the current Agent projection from the accepted event stream."
  @spec rebuild_agent_projection() ::
          {:ok, %{agents: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  defdelegate rebuild_agent_projection(), to: Jidoka.Agents, as: :rebuild_projection
end
