defmodule Jidoka.Runtime do
  use Boundary,
    deps: [Jidoka.{Accounts, Agents, Chat, Inference, Jido, Repo, Settings, Storage}],
    exports: [DecisionPolicy]

  @moduledoc """
  Activates saved Agents in the Jidoka Jido instance and persists their Sessions.
  """

  require Logger

  alias Jido.{Agent, Session, Signal}
  alias Jido.Agent.Address
  alias Jido.AgentServer
  alias Jido.AgentServer.{Pending, TurnResult}
  alias Jidoka.{Agents, Chat}
  alias Jidoka.Runtime.HeadlessSchedule
  alias Jidoka.Runtime.Run

  alias Jidoka.Runtime.{
    ChatReplyStream,
    CheckpointUpgrade,
    Decisions,
    HeadlessTasks,
    Instances,
    Operations,
    OperatorSkills,
    RepairHandoff,
    Reviews,
    Schedules,
    SessionStore,
    SessionTurn,
    TurnTrace,
    WorkStore
  }

  @doc "Lists the skills available in the owner's private Operator Chat."
  defdelegate operator_skills(), to: OperatorSkills, as: :catalog

  @instance Jidoka.Jido
  @definition_version "jidoka_runtime_definition_version"
  @turn_timeout 30_000

  @doc false
  defdelegate agent_instance_id(key), to: Instances, as: :id

  @doc false
  def create_agent_instance(definition, key, opts) do
    with {:ok, agent} <- agent_instance_id(key),
         {:ok, address} <- Jido.agent_address(@instance, agent) do
      locked({:agent, agent}, fn -> Instances.create(address, definition, opts) end)
    end
  end

  @doc "Lists durable instances without starting or stopping any Agent."
  defdelegate list_agent_instances(opts \\ []), to: Instances, as: :list

  @doc "Reads the indexed work and current residency of an instance."
  defdelegate get_agent_instance(id), to: Instances, as: :get

  @doc "Activates one exact saved definition revision at the Agent's stable Address."
  @spec activate_agent(String.t(), keyword()) ::
          {:ok, %{definition_version: pos_integer(), residency: :active}} | {:error, term()}
  def activate_agent(agent_id, definition_version: version)
      when is_integer(version) and version > 0 do
    with {:ok, address} <- Jido.agent_address(@instance, agent_id) do
      locked({:agent, address.id}, fn ->
        activate_current_revision(address, version)
      end)
    end
  end

  def activate_agent(_agent_id, _opts), do: {:error, :invalid_activation_options}

  defp activate_current_revision(%Address{id: "instance:" <> _} = address, version) do
    with {:ok, %{definition_version: ^version}, _} <- Instances.load(address),
         {:ok, worker} <- Jido.activate_agent(@instance, address),
         :ok <- AgentServer.await_ready(worker) do
      {:ok, %{definition_version: version, residency: :active}}
    else
      {:ok, _, _} -> {:error, :instance_revision_conflict}
      error -> error
    end
  end

  defp activate_current_revision(address, version) do
    with {:ok, policy} <- activation_policy(address.id, version) do
      activate_revision(address, version, policy)
    end
  end

  defp activation_policy(id, version) do
    case Agents.runtime_revision(id) do
      {:ok, %{code_owner: _owner, definition_version: ^version}} -> {:ok, :replace_older}
      {:ok, %{code_owner: _owner}} -> {:error, :code_agent_revision_not_current}
      {:error, :code_agent_not_declared} = error -> error
      _revision -> {:ok, :exact}
    end
  end

  @doc "Activates the saved Operator revision if the expected version is still current."
  def activate_operator(version) do
    with {:ok, address} <- Jido.agent_address(@instance, Agents.operator_id()) do
      locked({:agent, address.id}, fn ->
        activate_current_operator(address, version)
      end)
    end
  end

  defp activate_current_operator(address, version) do
    case Agents.operator() do
      {:ok, %{definition_version: ^version}} ->
        activate_revision(address, version, :replace_older)

      {:ok, %{definition_version: current}} ->
        {:error, {:agent_stream_conflict, current}}

      {:error, _reason} = error ->
        error
    end
  end

  defp activate_revision(address, version, policy) do
    with :ok <- ensure_checkpoint(address, version, policy),
         {:ok, worker} <- Jido.activate_agent(@instance, address),
         :ok <- AgentServer.await_ready(worker) do
      {:ok, %{definition_version: version, residency: :active}}
    end
  end

  @doc "Reads resident Agent and Chat room status without changing residency."
  def resident_agents do
    with agents when is_list(agents) <- Jido.list_agents(@instance),
         rooms when is_list(rooms) <- Jido.list_agents(@instance, partition: "chat") do
      entries =
        Enum.map(agents, fn {id, pid} -> {"Agents", id, pid} end) ++
          Enum.map(rooms, fn {id, pid} -> {"Chat", id, pid} end)

      rows =
        entries
        |> Enum.sort()
        |> Task.async_stream(&resident_summary/1)
        |> Enum.map(fn {:ok, row} -> row end)

      {:ok, rows}
    else
      {:error, _reason} -> {:error, :runtime_unavailable}
    end
  end

  @doc "Reports the configured Runtime and which services are running."
  def configuration_status do
    config = @instance.runtime_configuration()

    %{
      namespace: config.namespace,
      persistence: persistence_adapter(config.persistence),
      enabled?: Application.get_env(:jidoka, :jido_enabled, true),
      enabled_source:
        Application.get_env(
          :jidoka,
          :runtime_enabled_source,
          if(Application.get_env(:jidoka, :jido_enabled) == nil, do: :default, else: :application)
        ),
      runtime_running?: is_pid(Process.whereis(@instance)),
      reply_worker_running?: is_pid(Process.whereis(Jidoka.Runtime.ChatReplies))
    }
  end

  defp persistence_adapter({adapter, _opts}), do: adapter
  defp persistence_adapter(adapter), do: adapter

  defp resident_summary({partition, id, pid}) do
    details =
      case AgentServer.status(pid, 500) do
        %AgentServer.Status{} = status ->
          status
          |> Map.take([:residency, :ready?, :work_state, :queue_depth, :active_turn_id])
          |> Map.put(:namespace, status.agent_address.namespace)

        _unavailable ->
          %{residency: :unavailable}
      end

    Map.merge(details, %{id: id, partition: partition})
  catch
    :exit, _reason -> %{id: id, partition: partition, residency: :unavailable}
  end

  @doc "Reads Runtime residency without starting an Agent."
  def agent_status(agent_id) do
    with {:ok, %{definition_version: version}} <- Agents.get(agent_id),
         {:ok, address} <- Jido.agent_address(@instance, agent_id),
         {:ok, status} <- resident_status(address) do
      {:ok, Map.put(status, :saved_definition_version, version)}
    end
  end

  defp resident_status(address) do
    case Jido.resolve_agent(@instance, address) do
      {:ok, worker} ->
        with %AgentServer.Status{ready?: true, residency: :active, agent_activation_id: id} <-
               AgentServer.status(worker),
             %AgentServer.Snapshot{
               agent_activation_id: ^id,
               agent: %{metadata: %{@definition_version => version}}
             } <- AgentServer.snapshot(worker) do
          {:ok, %{residency: :active, definition_version: version}}
        else
          %AgentServer.Status{residency: residency} when residency != :active ->
            {:ok, %{residency: residency}}

          %AgentServer.Status{ready?: false} ->
            {:ok, %{residency: :activating}}

          _unavailable ->
            {:error, :runtime_status_unavailable}
        end

      {:error, :not_found} ->
        {:ok, %{residency: :inactive}}

      {:error, :recovering} ->
        {:ok, %{residency: :activating}}

      {:error, :passivating} ->
        {:ok, %{residency: :passivating}}

      {:error, _reason} = error ->
        error
    end
  catch
    :exit, {_reason, {:gen_statem, :call, _args}} -> {:error, :runtime_status_unavailable}
  end

  @doc """
  Runs a Signal and saves the next open Session. The Signal ID is the Turn ID.

  Pass the latest saved Session for a follow-up Turn. A new Session is bound to
  its Agent on the first successful save.

  An Action route accepts text in the Signal's `input` field and replies with
  text in `output`. Its trusted context includes the encoded `jidoka_session`
  by default. Pass `action_history: :none` for an Action that does not use the
  Session. Runtime still saves the full Session.

  A revised definition and its account take effect together. Runtime
  replaces an older idle worker before submitting the next Turn.

  An AI request uses the full Session by default. For a long ReAct conversation,
  set `context: %{max_messages: n, max_bytes: bytes}` in the request and pass
  `max_session_bytes: limit` to this function. Jido selects complete exchanges
  before submission. The limit applies to the encoded history. A Turn that
  cannot fit returns `{:error, {:session_too_large, actual, limit}}` before
  activation. Use the returned Session for the full history. The raw reply
  uses sequence numbers local to the submitted window.

  If the 30-second result wait expires, Runtime returns
  `{:error, {:turn_outcome_unknown, turn_id}}`.
  """
  @spec run_turn(String.t(), Session.t(), Signal.t(),
          action_history: :full | :none,
          max_session_bytes: pos_integer()
        ) ::
          {:ok, %{turn: TurnResult.t(), session: Session.t()}} | {:error, term()}
  def run_turn(agent_id, session, signal, opts \\ []) do
    case Keyword.get(opts, :action_history, :full) do
      history when history in [:full, :none] -> execute(agent_id, session, signal, :open, opts)
      _invalid -> {:error, :invalid_action_history}
    end
  end

  @doc """
  Runs one Signal, saves the closed Session, and passivates the Agent.

  This uses the same Signal contract as `run_turn/3`.
  If passivation fails after the save, the error includes the saved Session ID.
  """
  @spec run_session(String.t(), Session.t(), Signal.t()) ::
          {:ok, Session.t()} | {:error, term()}
  def run_session(agent_id, session, signal) do
    with {:ok, %{session: closed}} <- execute(agent_id, session, signal, :closed, []) do
      {:ok, closed}
    end
  end

  @doc false
  defdelegate start_operation(agent, input, opts), to: Run

  @doc false
  def get_operation(id, opts \\ [])

  def get_operation(id, []), do: with_operation(id, &recover_operation/2)

  # While a Turn holds the Agent, report the indexed state and do not wait.
  def get_operation(id, wait: false) do
    case with_operation(id, &recover_operation/2, 0) do
      {:error, :runtime_busy} -> Operations.read(id)
      result -> result
    end
  end

  defp recover_operation(op, :saved) do
    # A committed Session remains readable even if Jido is offline. Each read
    # can retry the acknowledgement without changing the saved reply.
    with {:ok, address} <- Jido.agent_address(@instance, op.agent_id) do
      acknowledge_headless(address, op.turn_id, host_run: :signal)
    end

    {:ok, op}
  end

  defp recover_operation(op, %{request: %{"phase" => "reserved"}} = write),
    do: Operations.pending(op, write)

  defp recover_operation(op, write) do
    with {:ok, address} <- Jido.agent_address(@instance, op.agent_id),
         {:ok, turn} <- Jido.turn_result(@instance, address, {:chain, op.turn_id}),
         false <- turn.status == :uncertain,
         :ok <- settle_operation(address, op, write, turn) do
      Operations.read(op.id)
    else
      true -> {:ok, op}
      {:error, :not_found} -> Operations.recover_wait(op)
      error -> error
    end
  end

  @doc false
  # A running Turn holds the Agent, so stop it first. Whoever holds the
  # Agent then saves the outcome: the run itself, or this call.
  def cancel_operation(id) do
    with {:ok, op, write} when write != :saved <- SessionStore.operation(id),
         {:ok, address} <- Jido.agent_address(@instance, op.agent_id),
         :ok <- cancel_runtime_turn(address, current_turn(address, op)) do
      settle = fn
        _op, :saved -> Operations.read(id)
        op, write -> settle_cancelled(address, op, write)
      end

      case with_operation(id, settle, 0) do
        {:error, :runtime_busy} -> Operations.read(id)
        result -> result
      end
    else
      {:ok, _op, :saved} -> {:error, :operation_finished}
      error -> error
    end
  end

  defp settle_cancelled(address, op, write) do
    with {:ok, turn} <- Jido.turn_result(@instance, address, {:chain, op.turn_id}),
         :ok <- settle_operation(address, op, write, turn) do
      Operations.read(op.id)
    end
  end

  # An answered wait continues the work in a new Turn. While this operation
  # is the Agent's open work, the Agent's active Turn is that Turn.
  defp current_turn(address, op) do
    with {:ok, %{status: status}} when status in [:waiting, :running] <- Operations.read(op.id),
         %{active_turn_id: id} when is_binary(id) <- Jido.status(@instance, address) do
      id
    else
      _other -> op.turn_id
    end
  end

  @doc false
  def operation_trace(id) do
    with {:ok, %{agent_id: agent}, _write} <- SessionStore.operation(id),
         do: SessionStore.trace(agent, id)
  end

  @doc false
  defdelegate subscribe_work(agent), to: SessionStore

  @doc false
  defdelegate unsubscribe_work(agent), to: SessionStore

  @doc false
  defdelegate list_decisions(caller), to: Decisions, as: :list

  @doc false
  def answer_decision(caller, decision, choice, opts \\ [])

  def answer_decision(caller, %{operation_id: _id} = decision, choice, opts)
      when not is_struct(decision) do
    answer = fn -> deliver_answer(caller, decision, choice) end

    case HeadlessTasks.bounded(answer, Keyword.get(opts, :wait, :infinity)) do
      {:done, result} -> result
      :pending -> {:ok, :pending}
    end
  end

  def answer_decision(_, _, _, _), do: {:error, :stale_decision}

  defp deliver_answer(caller, %{operation_id: id} = decision, choice) do
    with_operation(id, fn
      _op, :saved ->
        {:error, :stale_decision}

      op, write ->
        with {:ok, current} <- Operations.pending(op, write),
             {:ok, target, signal} <- Decisions.resolve(caller, current, decision, choice),
             {:ok, address} <- Jido.agent_address(@instance, op.agent_id),
             :ok <- Instances.verify(address),
             {:ok, turn} <- resume_wait(address, target, signal) do
          settle_operation(address, op, write, turn)
        end
    end)
  end

  @doc false
  defdelegate decision_proposal(caller, decision), to: Decisions, as: :proposal

  @doc false
  def reviews_child, do: Reviews

  defp with_operation(id, fun, retries \\ :infinity) do
    with {:ok, %{agent_id: agent}, _} <- SessionStore.operation(id) do
      locked({:agent, agent}, fn -> current_operation(id, agent, fun) end, retries)
    end
  end

  defp current_operation(id, agent, fun) do
    with {:ok, %{agent_id: ^agent} = op, write} <- SessionStore.operation(id), do: fun.(op, write)
  end

  # The worker checks the Turn and wait together at delivery, including when
  # activation must restore a passivated Agent. Never send an unguarded retry.
  defp resume_wait(address, {turn, _wait} = target, signal) do
    case Jido.call(@instance, address, signal, resume_wait: target, timeout: @turn_timeout) do
      {:error, reason} when reason in [:stale_turn, :stale_wait] -> {:error, :stale_decision}
      {:error, :timeout} -> {:error, {:turn_outcome_unknown, turn}}
      other -> other
    end
  catch
    :exit, _ -> {:error, {:turn_outcome_unknown, turn}}
  end

  defp settle_operation(_address, op, _write, %TurnResult{status: :waiting} = turn),
    do: Operations.record_wait(op.agent_id, op.turn_id, turn)

  defp settle_operation(address, op, write, turn) do
    %{"input" => input, "type" => type} = write.request["operation"]
    signal = Signal.new!(type, %{input: input}, id: op.turn_id, source: "/jidoka/recovery")

    with {:ok, _} <-
           finish_run(address, signal, input, [host_run: :signal], write, write.base, turn),
         do: :ok
  end

  @doc false
  defdelegate run(agent_id, input, opts), to: Jidoka.Runtime.Run

  @doc """
  Runs one headless Signal and saves its closed Session. Repeat the same Agent
  and Signal ID to recover its saved result. The Signal ID is the stable Turn ID.

  Pass `context: {module, function}` to add trusted context to a new Turn. The
  function receives the stable Agent ID and returns a map. Saved Turns bypass
  this callback.

  Pass `result: {module, function}` to handle the saved outcome before releasing
  the per-Agent lock. The callback receives the outcome as its only argument.
  Return `:ok`, `:terminal_failure`, or `{:error, reason}`. The last two are
  returned to the caller. A retry may call the callback again with a saved
  outcome, so the callback must be idempotent.
  """
  def run_headless(agent, signal, opts \\ []) do
    with {:ok, address, input} <- headless_input(agent, signal) do
      headless_lock(address, fn ->
        run_headless_work(address, signal, input, opts)
      end)
    end
  end

  @doc """
  Starts a headless turn under Jidoka's supervisor. Returns `{:error, :busy}`
  when the per-Agent lock is held. A caller can disconnect while the task runs.
  Accepts the same `:context` and `:result` callbacks as `run_headless/3`. Use
  `headless_outcome/2` for the saved outcome and `headless_status/1` for
  the local execution status, which includes the callback. The receipt's
  `:replayed?` field is true when the turn already had a saved outcome.
  """
  def start_headless(agent, signal, opts \\ []) do
    with {:ok, address, input} <- headless_input(agent, signal) do
      caller = self()
      ref = make_ref()

      notify = fn admission -> send(caller, {ref, admission}) end

      with {:ok, _pid} <- launch_headless(address, signal, input, opts, notify) do
        receive do
          {^ref, {:ok, replayed?}} ->
            {:ok,
             %{
               agent_id: address.id,
               turn_id: signal.id,
               session_id: SessionStore.headless_id(address.id, signal.id),
               replayed?: replayed?
             }}

          {^ref, {:error, _reason} = error} ->
            error
        after
          5_000 -> {:error, {:turn_outcome_unknown, signal.id}}
        end
      end
    end
  end

  defp launch_headless(address, signal, input, opts, notify) do
    Task.Supervisor.start_child(Jidoka.Runtime.HeadlessTasks, fn ->
      admit_headless(address, signal, input, opts, notify)
    end)
  end

  defp headless_input(agent, %Signal{id: turn} = signal)
       when is_binary(agent) and is_binary(turn) and byte_size(turn) in 1..255 do
    with {:ok, input} <- SessionTurn.input(signal),
         {:ok, address} <- Jido.agent_address(@instance, agent) do
      {:ok, address, input}
    end
  end

  defp headless_input(_agent, _signal), do: {:error, :invalid_headless_signal}

  defp run_headless_work(address, signal, input, opts, admit \\ fn _admission -> :ok end) do
    HeadlessTasks.track(address.id, fn ->
      with {:ok, outcome} <- run_headless_turn(address, signal, input, opts, admit),
           :ok <- handle_headless_result(Keyword.get(opts, :result), outcome) do
        {:ok, outcome}
      end
    end)
  end

  defp handle_headless_result(nil, _outcome), do: :ok
  defp handle_headless_result({module, function}, outcome), do: apply(module, function, [outcome])

  @doc "Reports the local headless run status for one Agent, including its result callback."
  defdelegate headless_status(agent), to: HeadlessTasks, as: :status

  defp headless_lock(address, fun) do
    case :global.trans({{__MODULE__, {:agent, address.id}}, self()}, fun, [node()], 0) do
      :aborted -> {:error, :busy}
      result -> result
    end
  end

  @doc "Reads a saved headless result for the specified Agent and Turn ID."
  defdelegate headless_outcome(agent, turn), to: SessionStore

  @doc "Lists saved headless session summaries for one Agent. Pass `:after` to continue a page."
  defdelegate headless_sessions(agent, opts \\ []), to: SessionStore, as: :list_headless

  @doc "Subscribes the caller to new saved headless runs for one Agent."
  defdelegate subscribe_headless_runs(agent), to: SessionStore, as: :subscribe_headless

  @doc "Reads the trace metadata of a saved headless session owned by the specified Agent."
  def headless_trace(agent, "headless_" <> _ = id) when is_binary(agent),
    do: SessionStore.trace(agent, id)

  def headless_trace(_agent, _id), do: {:error, :session_not_found}

  @doc """
  Builds a child specification for a host headless schedule.

  Set `:id`, `:agent`, `:interval` in milliseconds, `:signal` and `:result`.
  Both callbacks are `{module, function}` pairs. The signal callback receives
  a stable slot identifier and returns `{:ok, signal}` or `:skip`. Use that
  identifier as the Signal ID. The result callback receives the saved outcome
  and returns `:ok` on success. It must be safe to call again after restart.
  Pass the optional `:context` callback used by `run_headless/3`. The
  scheduler retries errors in the current slot and skips expired slots.
  By default, a different Signal ID fails with `:schedule_id_mismatch`.
  Use `identity: :legacy` only while migrating an existing builder.
  """
  def headless_schedule(opts), do: HeadlessSchedule.child_spec(opts)

  @doc false
  def headless_task_child, do: HeadlessTasks

  defp tracked_options("instance:" <> _, opts) do
    opts |> Keyword.put_new(:host_run, :signal) |> Keyword.put(:operation, true)
  end

  defp tracked_options(_, opts), do: opts

  defp run_headless_turn(address, signal, input, opts, admit) do
    opts = tracked_options(address.id, opts)

    case lookup_run(address.id, signal, opts) do
      {:ok, _result} = saved ->
        admit.({:ok, true})
        with :ok <- acknowledge_headless(address, signal.id, opts), do: saved

      {:pending, %{request: %{"phase" => "reserved", "digest" => digest}} = write} ->
        admit.({:ok, false})
        submit_headless(address, signal, input, opts, write, digest)

      {:pending, write} ->
        admit.({:ok, true})

        case Jido.turn_result(@instance, address, {:chain, signal.id}) do
          {:ok, turn} -> finish_run(address, signal, input, opts, write, write.base, turn)
          {:error, :not_found} -> {:error, {:turn_outcome_unknown, signal.id}}
          error -> error
        end

      {:new, digest} ->
        admit.({:ok, false})
        session = Session.new(id: SessionStore.headless_id(address.id, signal.id))

        with {:ok, write} <- SessionStore.prepare(address.id, session, signal.id) do
          submit_headless(address, signal, input, opts, write, digest)
        end

      {:error, _reason} = error ->
        admit.(error)
        error
    end
  end

  defp admit_headless(address, signal, input, opts, notify) do
    case headless_lock(address, fn ->
           run_headless_work(address, signal, input, opts, notify)
           :ok
         end) do
      {:error, :busy} = busy -> notify.(busy)
      :ok -> :ok
    end
  end

  defp lookup_run(agent, signal, opts) do
    if opts[:host_run] do
      with {:ok, digest} <- Run.digest(signal) do
        find_request(agent, signal.id, digest, digest)
      end
    else
      find_request(agent, signal.id, {:legacy, signal}, nil)
    end
  end

  defp find_request(agent, id, request, digest) do
    case SessionStore.headless_request(agent, id, request) do
      {:error, :session_not_found} -> {:new, digest}
      result -> result
    end
  end

  defp finish_run(
         address,
         signal,
         _,
         _,
         %{request: %{"operation" => _}},
         _,
         %TurnResult{status: :waiting} = turn
       ) do
    with :ok <- Operations.record_wait(address.id, signal.id, turn),
         do: {:error, {:turn_outcome_unknown, signal.id}}
  end

  defp finish_run(_, signal, _, _, _, _, %TurnResult{status: status})
       when status in [:waiting, :uncertain], do: {:error, {:turn_outcome_unknown, signal.id}}

  defp finish_run(address, signal, input, opts, write, session, turn) do
    # The saved Session belongs to the original request, even for a review successor.
    {next, result} = headless_session(session, signal, input, %{turn | turn_id: signal.id})
    metadata = %{"jidoka_headless" => result}

    metadata =
      case write do
        %{request: request} ->
          Map.put(metadata, "jidoka_request", Operations.saved_request(request))

        _ ->
          metadata
      end

    closed = next |> Session.put_metadata(metadata) |> Session.close()

    with :ok <- WorkStore.append(write, signal.id, closed),
         :ok <- acknowledge_headless(address, signal.id, opts) do
      {:ok, result}
    else
      {:error, _} = error ->
        if opts[:host_run], do: {:error, {:turn_outcome_unknown, signal.id}}, else: error
    end
  end

  defp submit_headless(address, signal, input, opts, write, digest) do
    with {:ok, turn, claimed} <- headless_result(address, signal, input, opts, write, digest) do
      finish_run(address, signal, input, opts, claimed, write.base, turn)
    end
  end

  defp headless_result(address, signal, input, opts, write, digest) do
    key = if digest, do: {:chain, signal.id}, else: signal.id

    with {:error, :not_found} <- Jido.turn_result(@instance, address, key),
         {:ok, worker, %{definition_version: version} = revision} <-
           activate_headless(address, signal, opts, write),
         %AgentServer.Status{work_state: :idle, queue_depth: 0, admission: :open} <-
           AgentServer.status(worker),
         {:error, :not_found} <- Jido.turn_result(@instance, address, key),
         {:ok, context} <- headless_context(address.id, Keyword.get(opts, :context)),
         context = Map.put_new(context, :jido_ai_dispatch, Reviews.dispatch(address.id)),
         definition_id = Map.get(revision, :id, address.id),
         {:ok, context} <- bind_revision(definition_id, revision, context),
         write = Operations.prepare(write, signal, input, definition_id, opts),
         {:ok, claimed} <- reserve_run(write, signal.id, digest, version, context) do
      dispatch_headless(address, signal, claimed, context)
    else
      %AgentServer.Status{} -> {:error, :busy}
      {:ok, %TurnResult{} = retained} when is_nil(digest) -> {:ok, retained, write}
      {:ok, %TurnResult{}} -> {:error, :unverified_turn}
      result -> result
    end
  end

  # The marker is durable before dispatch. A lost reply cannot authorize a
  # second submission. Preserve the existing error contract for ordinary runs.
  defp dispatch_headless(address, signal, write, context) do
    with %Pending{} = pending <-
           send_turn(address, signal, write.base,
             result_handoff: true,
             additional_context: context
           ),
         {:ok, turn} <- await_turn(pending, signal.id, 300_000) do
      {:ok, turn, write}
    else
      {:error, _} when is_map_key(write, :operation) ->
        {:error, {:turn_outcome_unknown, signal.id}}

      error ->
        error
    end
  catch
    :exit, _ when is_map_key(write, :operation) -> {:error, {:turn_outcome_unknown, signal.id}}
  end

  defp reserve_run(write, _id, nil, _version, _context), do: {:ok, write}

  defp reserve_run(%{request: request} = write, id, _, _, context) do
    if request["connection"] == connection_ref(context),
      do: WorkStore.begin_submission(write, id),
      else: {:error, :inference_connection_changed}
  end

  defp reserve_run(write, id, digest, version, context) do
    with {:ok, reserved} <-
           SessionStore.reserve_run(write, id, digest, version, connection_ref(context)),
         do: WorkStore.begin_submission(reserved, id)
  end

  defp connection_ref(%{jido_ai_inference_binding: {name, version}}),
    do: %{"id" => name, "version" => version}

  defp connection_ref(_), do: nil

  defp headless_context(_agent, nil), do: {:ok, %{}}

  defp headless_context(agent, {module, function}) when is_atom(module) and is_atom(function) do
    case apply(module, function, [agent]) do
      context when is_map(context) and not is_struct(context) -> {:ok, context}
      _other -> {:error, :invalid_headless_context}
    end
  end

  defp headless_context(_agent, _invalid), do: {:error, :invalid_headless_context}

  defp activate_headless(%Address{id: "instance:" <> _} = address, signal, opts, _write) do
    Instances.activate(address, signal, opts)
  end

  defp activate_headless(address, signal, opts, write) do
    with {:ok, %{definition_version: version} = revision} <- Agents.runtime_revision(address.id),
         :ok <- check_reserved_revision(write, version),
         {:ok, definition} <- Agents.load_definition(address.id, version),
         :ok <- Run.check_route(definition, signal, opts),
         :ok <- ensure_loaded_checkpoint(address, version, :replace_older, :allowed, definition),
         {:ok, worker} <- Jido.activate_agent(@instance, address) do
      {:ok, worker, revision}
    end
  end

  defp check_reserved_revision(%{request: %{"definition_version" => selected}}, current)
       when selected != current, do: {:error, {:agent_stream_conflict, current}}

  defp check_reserved_revision(_, _), do: :ok

  defp headless_session(session, signal, input, %TurnResult{status: :committed} = turn) do
    case SessionTurn.append(session, signal, input, turn) do
      {:ok, next} ->
        data = turn.reply.data
        status = data[:status] || data["status"] || :completed
        output = data[:output] || data["output"]
        output = if status in [:completed, "completed"] and is_binary(output), do: output
        {next, headless_record(session, signal, to_string(status), output)}

      {:error, :invalid_session_result} ->
        failed_headless_session(session, signal, "invalid_session_result")
    end
  end

  defp headless_session(session, signal, _input, %TurnResult{status: status}) do
    failed_headless_session(session, signal, to_string(status))
  end

  defp failed_headless_session(session, signal, status) do
    next =
      Session.append(session, %{
        kind: :headless_outcome,
        payload: %{"status" => status},
        refs: %{"turn_id" => signal.id}
      })

    {next, headless_record(session, signal, status, nil)}
  end

  defp headless_record(session, signal, status, output) do
    %{"session_id" => session.id, "turn_id" => signal.id, "status" => status, "output" => output}
  end

  defp acknowledge_headless(address, turn, opts) do
    key = if opts[:host_run], do: {:chain, turn}, else: turn

    case Jido.turn_result(@instance, address, key) do
      {:ok, %{turn_id: terminal}} -> Jido.acknowledge_turn_result(@instance, address, terminal)
      {:error, :not_found} -> :ok
      {:error, _reason} = error -> error
    end
  end

  @doc "Reads a saved Session and its Thread without activating an Agent."
  @spec get_session(String.t()) :: {:ok, Session.t()} | {:error, term()}
  defdelegate get_session(session_id), to: SessionStore, as: :get

  @doc "Reads a saved session trace for the specified Agent."
  defdelegate session_trace(agent_id, session_id), to: SessionStore, as: :trace

  @doc false
  defdelegate session_trace_payload(agent_id, session_id, entry_id),
    to: SessionStore,
    as: :trace_payload

  @doc "Finds the Agent and trace metadata for an exact saved Session ID."
  def session_trace(session_id), do: SessionStore.trace(nil, session_id)

  @doc false
  defdelegate lua_calls(session_id, turn_id), to: SessionStore

  @doc false
  def chat_reply_child, do: {Jidoka.Runtime.ChatReplies, []}

  @doc false
  def turn_history_child, do: Jidoka.Runtime.TurnHistoryIndexer

  @doc false
  defdelegate index_turn_history(), to: Jidoka.Runtime.TurnHistoryIndexer, as: :run_batch

  @doc false
  def schedules_child, do: {Schedules, []}

  @doc false
  defdelegate agent_schedules(owner), to: Schedules, as: :list

  @doc false
  defdelegate set_agent_schedule(owner, agent, schedule, enabled?, version),
    to: Schedules,
    as: :set

  @doc false
  defdelegate test_run_child(), to: Jidoka.Runtime.TestRuns, as: :child_spec

  @doc false
  defdelegate start_test(owner, agent, request), to: Jidoka.Runtime.TestRuns, as: :start

  @doc false
  defdelegate get_test(owner, agent, id), to: Jidoka.Runtime.TestRuns, as: :get

  @doc false
  defdelegate get_chat_test(owner, room, id), to: Jidoka.Runtime.TestRuns

  @doc false
  defdelegate list_chat_tests(owner, room, cursor), to: Jidoka.Runtime.TestRuns

  @doc false
  def run_chat_turn(agent_id, room, session, signal) do
    with {:ok, input} <- SessionTurn.input(signal),
         {:ok, address} <- Jido.agent_address(@instance, agent_id) do
      with_session_locks(session.id, address.id, fn ->
        retained_turn(address, room, session, signal, input)
      end)
    end
  end

  defp with_session_locks(session_id, agent_id, fun) do
    locked({:session, session_id}, fn -> locked({:agent, agent_id}, fun) end)
  end

  @doc false
  def cancel_chat_turn(caller, room_id, agent_id, turn_id) do
    locked({:chat_admission, turn_id}, fn ->
      with {:ok, work} <- Chat.authorized_turn(caller, room_id, agent_id, turn_id) do
        cancel_chat_work(work)
      end
    end)
  end

  defp cancel_chat_work(%{status: :prepared} = work) do
    with {:ok, address} <- Jido.agent_address(@instance, work.agent_id),
         :ok <- cancel_runtime_turn(address, work.id) do
      Chat.reply_work({:cancel, work})
    end
  end

  defp cancel_chat_work(work), do: Chat.reply_work({:cancel, work})

  defp cancel_runtime_turn(address, turn_id) do
    case Jido.cancel_turn(@instance, address, turn_id) do
      :ok ->
        :ok

      {:error, reason} when reason in [:not_found, :not_running, :stale_turn] ->
        case Jido.turn_result(@instance, address, turn_id) do
          {:ok, %TurnResult{status: :cancelled}} -> :ok
          {:ok, %TurnResult{}} -> {:error, :turn_not_cancelable}
          {:error, :not_found} -> :ok
          {:error, _reason} = error -> error
        end

      {:error, _reason} = error ->
        error
    end
  catch
    :exit, {:timeout, _call} -> {:error, :cancellation_pending}
  end

  @doc false
  def acknowledge_chat_turn(agent_id, turn_id) do
    with {:ok, address} <- Jido.agent_address(@instance, agent_id) do
      locked({:agent, address.id}, fn ->
        acknowledge_result(address, turn_id)
      end)
    end
  end

  defp acknowledge_result(address, turn_id) do
    case Jido.turn_result(@instance, address, turn_id) do
      {:ok, _turn} -> Jido.acknowledge_turn_result(@instance, address, turn_id)
      {:error, :not_found} -> inactive_turn(address, turn_id)
      error -> error
    end
  end

  @doc false
  def close_chat_session(agent_id, %Session{} = session) do
    locked({:session, session.id}, fn ->
      with {:ok, write} <- SessionStore.prepare(agent_id, session) do
        SessionStore.close(write)
      end
    end)
  end

  defp retained_turn(address, room, session, signal, input) do
    with {:ok, turn} <- submit_with_upgrade(address, room, session, signal) do
      observe_chat_turn(signal.id, :runtime_result, %{
        status: turn.status,
        activation_id: turn.agent_activation_id,
        durability: turn.durability
      })

      retain_result(address.id, session, signal, input, turn)
    end
  end

  defp retain_result(agent_id, session, signal, input, turn) do
    case turn do
      %TurnResult{status: :committed} ->
        with :ok <- save_chat_turn(agent_id, session, signal, input, turn) do
          observe_chat_turn(signal.id, :session_saved, %{status: :ok})
          {:ok, turn}
        end

      %TurnResult{status: :cancelled} ->
        {:error, :turn_cancelled}

      %TurnResult{} ->
        {:error, :chat_turn_failed}
    end
  end

  defp save_chat_turn(agent_id, session, signal, input, turn) do
    if session.metadata["chat_turn_id"] == signal.id do
      :ok
    else
      with {:ok, write} <- SessionStore.prepare(agent_id, session),
           {:ok, next} <- SessionTurn.append(session, signal, input, turn) do
        next = Session.put_metadata(next, Map.put(next.metadata, "chat_turn_id", signal.id))
        SessionStore.append(write, signal.id, next)
      end
    end
  end

  # Reading a saved Agent fails when a release changed a reasoning Flow it
  # references. Upgrade the saved references once, then submit again.
  defp submit_with_upgrade(address, room, session, signal) do
    case find_or_submit(address, room, session, signal) do
      {:error, %{code: :changed_reference}} ->
        with :ok <- upgrade_saved_agent(address),
             do: find_or_submit(address, room, session, signal)

      result ->
        result
    end
  end

  defp upgrade_saved_agent(address) do
    with {:ok, %{definition_version: version}} <- Agents.runtime_revision(address.id),
         {:ok, definition} <- Agents.load_definition(address.id, version),
         do: upgrade_checkpoint(address, definition.module || Agent)
  end

  defp find_or_submit(address, %{id: room_id} = room, session, signal) do
    result =
      locked({:chat_admission, signal.id}, fn ->
        case Chat.reply_work({:get, signal.id}) do
          {:ok, %{status: :prepared, room_id: ^room_id} = work} ->
            admit_chat_turn(address, room, session, signal, work)

          {:ok, %{failure: "cancelled"}} ->
            {:error, :turn_cancelled}

          {:ok, _work} ->
            {:error, :reply_conflict}

          {:error, _reason} = error ->
            error
        end
      end)

    case result do
      %Pending{} = pending -> await_turn(pending, signal.id)
      result -> result
    end
  end

  defp admit_chat_turn(address, room, session, signal, work) do
    case Jido.turn_result(@instance, address, signal.id) do
      {:ok, turn} ->
        {:ok, turn}

      {:error, :not_found} ->
        with {:ok, worker} <- activate_current(address),
             %AgentServer.Status{
               work_state: :idle,
               queue_depth: 0,
               admission: :open,
               agent_activation_id: activation_id
             } <-
               AgentServer.status(worker),
             {:error, :not_found} <- Jido.turn_result(@instance, address, signal.id) do
          observe_chat_turn(signal.id, :agent_ready, %{activation_id: activation_id})
          context = chat_turn_context(address.id, room, work)
          signal = put_in(signal.data.stream, Map.has_key?(context, :jido_ai_dispatch))

          pending =
            send_turn(address, signal, session,
              result_handoff: true,
              additional_context: context
            )

          confirm_submission(pending, worker, signal.id, activation_id)
        else
          {:ok, %TurnResult{}} = result -> result
          %AgentServer.Status{} -> {:error, :chat_turn_in_progress}
          {:error, _reason} = error -> error
        end

      {:error, _reason} = error ->
        error
    end
  end

  # The status call follows submission from this process. Keep the
  # admission lock until the worker has handled the submission.
  defp confirm_submission(%Pending{} = pending, worker, turn_id, activation_id) do
    observe_chat_turn(turn_id, :submitted, %{activation_id: activation_id})
    AgentServer.status(worker)
    pending
  end

  defp confirm_submission(result, _worker, _turn_id, _activation_id), do: result

  defp observe_chat_turn(turn_id, stage, details) do
    TurnTrace.record(turn_id, stage, details)

    :telemetry.execute(
      [:jidoka, :runtime, :turn],
      %{system_time: System.system_time(:millisecond)},
      Map.merge(details, %{turn_id: turn_id, stage: stage})
    )
  end

  defp chat_turn_context(
         "operator",
         %{id: room_id, kind: :dm, owner: {:human, owner_id}, agents: [%{agent_id: "operator"}]} =
           room,
         work
       ) do
    tools =
      case room do
        %{direct_agent_id: "operator"} ->
          [
            OperatorSkills,
            {RepairHandoff, %{owner_id: owner_id, room_id: room_id, parent_turn: work.id}}
          ]

        _other ->
          [OperatorSkills]
      end

    %{
      jidoka_chat_automatic_reply: true,
      jidoka_chat_room_id: room_id,
      jidoka_operator_dm_id: room_id,
      jido_ai_tool_sources: tools,
      jido_ai_dispatch: ChatReplyStream.dispatch(owner_id, work)
    }
  end

  defp chat_turn_context("operator", %{id: room_id}, _work),
    do: %{jidoka_chat_automatic_reply: true, jidoka_chat_room_id: room_id}

  defp chat_turn_context(_agent_id, _room, _work), do: %{jidoka_chat_automatic_reply: true}

  defp inactive_turn(address, turn_id) do
    case Jido.resolve_agent(@instance, address) do
      {:ok, worker} ->
        case AgentServer.status(worker) do
          %AgentServer.Status{active_turn_id: ^turn_id} -> {:error, :chat_turn_in_progress}
          %AgentServer.Status{queue_depth: 0} -> :ok
          _other -> {:error, :chat_turn_in_progress}
        end

      {:error, :not_found} ->
        :ok

      {:error, _reason} = error ->
        error
    end
  end

  defp execute(agent_id, session, signal, status, opts) do
    with {:ok, session} <- open_session(session),
         {:ok, input} <- SessionTurn.input(signal),
         {:ok, address} <- Jido.agent_address(@instance, agent_id) do
      with_session_locks(session.id, address.id, fn ->
        execute_turn(address, session, signal, input, status, opts)
      end)
    end
  end

  defp execute_turn(address, session, signal, input, status, opts) do
    with {:ok, write} <- SessionStore.prepare(address.id, session, signal.id),
         {:ok, submitted} <- SessionTurn.for_submission(session, signal, opts),
         {:ok, revision} <- Agents.runtime_revision(address.id),
         {:ok, context} <- bind_revision(address.id, revision, %{}),
         {:ok, worker} <- activate_session(address, revision, context),
         {:ok, %TurnResult{status: :committed} = turn} <-
           submit_turn(address, signal, submitted, Keyword.take(opts, [:action_history]), context),
         {:ok, next} <- SessionTurn.append(session, signal, input, turn, submitted),
         saved = close(next, status),
         :ok <- SessionStore.append(write, signal.id, saved),
         :ok <- finish(status, worker, saved.id) do
      {:ok, %{turn: turn, session: saved}}
    else
      {:ok, %TurnResult{} = turn} -> {:error, {:turn_not_committed, turn}}
      {:error, _reason} = error -> error
    end
  end

  defp submit_turn(address, signal, session, opts, context) do
    with %Pending{} = pending <-
           send_turn(address, signal, session, Keyword.put(opts, :additional_context, context)) do
      await_turn(pending, signal.id)
    end
  end

  defp bind_revision(agent, revision, context) do
    Jidoka.Inference.bind_context(
      agent,
      revision.definition_version,
      context,
      Map.get(revision, :inference_connection_id)
    )
  end

  defp send_turn(address, signal, session, opts) do
    action_history = Keyword.get(opts, :action_history, :full)

    context =
      session
      |> SessionTurn.context(signal, action_history)
      |> Map.merge(Keyword.get(opts, :additional_context, %{}))

    context =
      Map.put_new(
        context,
        :jido_ai_inference_client,
        Application.get_env(:jidoka, :inference_client, Jidoka.Inference.Client)
      )

    Jido.submit(@instance, address, signal,
      turn_id: signal.id,
      context: context,
      result_handoff: Keyword.get(opts, :result_handoff, false)
    )
  end

  defp await_turn(pending, turn_id, timeout \\ @turn_timeout) do
    case AgentServer.await(pending, timeout) do
      {:error, :timeout} ->
        AgentServer.abandon(pending)
        {:error, {:turn_outcome_unknown, turn_id}}

      result ->
        result
    end
  end

  # A continuation can reuse the validation of its committed entries. Check
  # the header here. SessionStore.prepare/3 must verify the transcript before
  # any projection, activation or submission.
  defp open_session(
         %Session{
           status: :open,
           rev: rev,
           thread:
             %Jido.Thread{
               entries: [_ | _] = entries,
               rev: count,
               stats: %{entry_count: count} = stats
             } = thread
         } = session
       )
       when map_size(stats) == 1 and count === length(entries) and rev >= count do
    empty = %{thread | entries: [], rev: 0, stats: %{entry_count: 0}}

    with {:ok, _header} <- Session.decode(%{session | thread: empty}) do
      {:ok, session}
    end
  end

  defp open_session(session) do
    case Session.decode(session) do
      {:ok, %Session{status: :closed}} -> {:error, :session_closed}
      result -> result
    end
  end

  defp activate(address, version) do
    case Jido.activate_agent(@instance, address) do
      {:error, :not_found} ->
        with :ok <- ensure_checkpoint(address, version),
             do: Jido.activate_agent(@instance, address)

      {:error, %{code: :changed_reference}} ->
        # ensure_checkpoint upgrades the saved references before the retry.
        with :ok <- ensure_checkpoint(address, version),
             do: Jido.activate_agent(@instance, address)

      result ->
        result
    end
  end

  # A saved account must never run on an older worker. A switch back to
  # direct credentials also requires the new definition.
  defp activate_session(address, %{definition_version: 1} = revision, context)
       when not is_map_key(revision, :code_owner) and
              not is_map_key(context, :jido_ai_inference_binding),
       do: activate(address, 1)

  defp activate_session(address, revision, _context),
    do: activate_saved(address, revision.definition_version)

  defp activate_current(address) do
    with {:ok, %{definition_version: version} = revision} <- Agents.runtime_revision(address.id) do
      if Map.has_key?(revision, :code_owner) or
           (address.id == Agents.operator_id() and version > 1) do
        activate_saved(address, version)
      else
        activate(address, version)
      end
    end
  end

  defp activate_saved(address, version) do
    with :ok <- ensure_checkpoint(address, version, :replace_older),
         do: Jido.activate_agent(@instance, address)
  end

  defp ensure_checkpoint(address, version, policy \\ :exact, upgrade \\ :allowed)

  defp ensure_checkpoint(%Address{id: id} = address, version, policy, upgrade) do
    with {:ok, definition} <- Agents.load_definition(id, version) do
      ensure_loaded_checkpoint(address, version, policy, upgrade, definition)
    end
  end

  defp ensure_loaded_checkpoint(%Address{id: id} = address, version, policy, upgrade, definition) do
    module = definition.module || Agent

    case Jido.Persistence.load_agent_with_revision(@instance, module, id,
           instance: @instance,
           partition: address.partition
         ) do
      {:ok, %Agent{metadata: %{@definition_version => ^version}} = saved, _revision} ->
        verify_code_checkpoint(id, saved, version, {:ok, definition})

      {:ok, %Agent{metadata: %{@definition_version => previous}} = saved, _revision}
      when policy == :replace_older and previous < version ->
        definition = %{definition | module: module}

        with :ok <- verify_code_checkpoint(id, saved, previous, :load) do
          replace_checkpoint(address, saved, definition, version)
        end

      {:ok, _agent, _revision} ->
        {:error, :instance_revision_conflict}

      {:error, :not_found} ->
        metadata = Map.put(definition.metadata, @definition_version, version)
        definition = %{definition | module: module, metadata: metadata}

        with {:ok, ^address} <- Jido.create_agent(@instance, address, definition), do: :ok

      {:error, %{code: :changed_reference}} when upgrade == :allowed ->
        with :ok <- upgrade_checkpoint(address, module),
             do: ensure_checkpoint(address, version, policy, :done)

      {:error, _reason} = error ->
        error
    end
  end

  defp verify_code_checkpoint(id, saved, version, expected) do
    if Agents.code_agent_declared?(id) do
      expected = if expected == :load, do: Agents.load_definition(id, version), else: expected
      stored = Agent.definition(saved)
      metadata = Map.delete(stored.metadata, @definition_version)

      # A reviewed reference upgrade can advance the native Jido version.
      with {:ok, definition} <- expected,
           true <- stored.vsn >= definition.vsn,
           true <- %{stored | metadata: metadata, vsn: definition.vsn} == definition do
        :ok
      else
        _mismatch -> {:error, {:code_agent_checkpoint_conflict, id, version}}
      end
    else
      :ok
    end
  end

  # A release can change the code of a reasoning Flow that a saved Agent
  # references. The upgrade Action accepts only the reviewed Flows.
  defp upgrade_checkpoint(address, module) do
    case Jido.Persistence.upgrade_agent(@instance, module, address.id, CheckpointUpgrade,
           instance: @instance,
           partition: address.partition
         ) do
      {:ok, _agent, revision} ->
        Logger.info(
          "Accepted current reasoning code for saved Agent #{address.id} at checkpoint #{revision}"
        )

        :ok

      {:error, _reason} = error ->
        error
    end
  end

  defp replace_checkpoint(address, saved, definition, version) do
    metadata = Map.put(definition.metadata, @definition_version, version)

    with :ok <- stop_idle_agent(address),
         {:ok, ^address} <-
           Jido.replace_agent(@instance, address, %{definition | metadata: metadata},
             expected: Agent.definition(saved)
           ) do
      :ok
    end
  end

  defp stop_idle_agent(address) do
    case Jido.resolve_agent(@instance, address) do
      {:ok, worker} ->
        case AgentServer.status(worker) do
          %AgentServer.Status{work_state: :idle, queue_depth: 0} ->
            Jido.stop_agent(@instance, worker)

          %AgentServer.Status{} ->
            {:error, :chat_turn_in_progress}
        end

      {:error, :not_found} ->
        :ok

      error ->
        error
    end
  end

  defp close(session, :open), do: session
  defp close(session, :closed), do: Session.close(session)

  defp finish(:open, _worker, _session_id), do: :ok

  defp finish(:closed, worker, session_id) do
    case Jido.stop_agent(@instance, worker) do
      :ok -> :ok
      {:error, reason} -> {:error, {:agent_stop_failed, session_id, reason}}
    end
  catch
    :exit, {:timeout, _call} -> {:error, {:agent_stop_failed, session_id, :timeout}}
  end

  # The instance is local. Use separate locks for each Agent and Session so
  # independent work can proceed and a competing call cannot reuse stale history.
  defp locked(resource, fun, retries \\ :infinity) do
    case :global.trans({{__MODULE__, resource}, self()}, fun, [node()], retries) do
      :aborted -> {:error, :runtime_busy}
      result -> result
    end
  end
end
