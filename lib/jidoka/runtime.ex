defmodule Jidoka.Runtime do
  use Boundary,
    deps: [Jidoka.Jido],
    exports: [AgentInput]

  @moduledoc """
  Owns Jidoka Agent pool lifecycle, calls, and live inspection.

  The selected `Jido` instance supplies one DynamicSupervisor and one unique
  Registry. This module is a stateless product boundary over that pool. The
  durable API accepts only Runtime-owned Agent inputs. The internal Chat API
  owns transient room processes in a separate partition. This module does not
  read Agent persistence bytes.
  """

  alias Jido.AgentServer.{Pending, Status, TurnResult}
  alias Jido.{Agent, Signal}
  alias Jido.Signal.Codec, as: SignalCodec
  alias Jidoka.Runtime.AgentInput

  @chat_partition "chat"
  @default_timeout 60_000

  @type call_result :: map()

  @type observation :: %{
          required(:lifecycle) => :absent | :dormant | :hibernated | :running | :unavailable,
          required(:materialized) => boolean(),
          required(:running) => boolean(),
          required(:state) => map() | nil,
          required(:error) => term() | nil
        }

  @doc "Creates or confirms one inactive durable Agent record."
  @spec provision(AgentInput.t(), keyword()) :: :ok | {:error, term()}
  def provision(agent, opts) do
    with :ok <- AgentInput.validate(agent),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config),
         {:ok, source} <-
           normalize_agent_source(Agent.instantiate(agent.jido_definition, id: agent.id)),
         :ok <- run_step(config, :before_agent_provision, agent.id),
         :ok <- create_or_confirm_agent(agent, ref, source, config),
         do: run_step(config, :after_agent_provision, agent.id)
  end

  @doc "Confirms that one exact inactive durable Agent record exists."
  @spec confirm_provisioned(AgentInput.t(), keyword()) :: :ok | {:error, term()}
  def confirm_provisioned(agent, opts) do
    with :ok <- AgentInput.validate(agent),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config),
         do: confirm_durable_agent(agent, ref, config)
  end

  @doc "Reconciles one complete set of enabled Agents with the Agent pool."
  @spec reconcile([AgentInput.t()], keyword()) :: :ok | {:error, term()}
  def reconcile(agents, opts \\ []) do
    with {:ok, agents} <- validate_agent_set(agents),
         {:ok, config} <- config(opts),
         :ok <- preflight(agents, config),
         :ok <- stop_unexpected(agents, config),
         do: start_eager(agents, config)
  end

  @doc "Returns current process, state, and persistence data for one Agent."
  @spec observe(AgentInput.t(), keyword()) :: observation() | {:error, term()}
  def observe(agent, opts) do
    with :ok <- AgentInput.validate(agent),
         {:ok, config} <- config(opts) do
      observe_valid(agent, config)
    end
  end

  @doc "Starts or restores one enabled Agent, then calls it through its stable Agent Address."
  @spec call(AgentInput.t(), Signal.t(), keyword()) ::
          {:ok, call_result()} | {:error, term()}
  def call(agent, signal, opts) do
    with :ok <- AgentInput.validate(agent),
         :ok <- enabled_for_call(agent),
         :ok <- trusted_signal(signal),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config),
         :ok <- ensure_running(agent, ref, config),
         do: dispatch_call(ref, signal, config)
  end

  @doc "Calls one enabled Agent only if its exact definition is already live."
  @spec dispatch(AgentInput.t(), Signal.t(), keyword()) ::
          {:ok, call_result()} | {:error, term()}
  def dispatch(agent, signal, opts) do
    with :ok <- AgentInput.validate(agent),
         :ok <- enabled_for_call(agent),
         :ok <- trusted_signal(signal),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config),
         :ok <- exact_live_definition(agent, ref, config),
         do: dispatch_call(ref, signal, config)
  end

  @doc "Starts or restores one enabled Agent without sending work to it."
  @spec materialize(AgentInput.t(), keyword()) :: :ok | {:error, term()}
  def materialize(agent, opts) do
    with :ok <- AgentInput.validate(agent),
         :ok <- enabled_for_lifecycle(agent),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config),
         :ok <- run_step(config, :before_agent_materialize, agent.id),
         :ok <- ensure_running(agent, ref, config),
         do: run_step(config, :after_agent_materialize, agent.id)
  end

  @doc "Persists and stops one enabled Agent."
  @spec hibernate(AgentInput.t(), keyword()) :: :ok | {:error, term()}
  def hibernate(agent, opts) do
    with :ok <- AgentInput.validate(agent),
         :ok <- enabled_for_lifecycle(agent),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config),
         :ok <- live_definition_if_present(agent, ref, config),
         do: deactivate_ref(ref, config)
  end

  @doc "Starts or restores one enabled Agent."
  @spec thaw(AgentInput.t(), keyword()) :: :ok | {:error, term()}
  def thaw(agent, opts) do
    with :ok <- AgentInput.validate(agent),
         :ok <- enabled_for_lifecycle(agent),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config),
         do: ensure_running(agent, ref, config)
  end

  @doc "Deletes one inactive durable Agent and lets Jido retain its native tombstone."
  @spec delete(AgentInput.t(), keyword()) :: :ok | {:error, term()}
  def delete(agent, opts) do
    with :ok <- AgentInput.validate(agent),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config),
         {:ok, delete?} <- prepare_delete(agent, ref, config) do
      if delete? do
        with :ok <- run_step(config, :before_agent_delete, agent.id),
             :ok <- delete_ref(ref, config),
             do: run_step(config, :after_agent_delete, agent.id)
      else
        :ok
      end
    end
  end

  defp prepare_delete(agent, ref, config) do
    case agent_status(ref, config) do
      {:error, :deleted} ->
        {:ok, false}

      %Status{} ->
        with :ok <- live_definition_if_present(agent, ref, config),
             :ok <- deactivate_ref(ref, config),
             do: {:ok, true}

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp delete_ref(ref, config) do
    config
    |> runtime_result(
      fn _timeout -> jido_operation(config, :delete_agent, [ref, []]) end,
      {:indeterminate, :deletion_timeout}
    )
    |> normalize_runtime_result()
  end

  @doc "Validates or resets one inactive Agent checkpoint for a candidate definition."
  @spec prepare_definition(
          AgentInput.t(),
          AgentInput.t(),
          :preserve | :reset,
          keyword()
        ) :: :ok | {:error, term()}
  def prepare_definition(source, candidate, policy, opts) do
    with :ok <- AgentInput.validate(source),
         :ok <- AgentInput.validate(candidate),
         :ok <- definition_identity(source, candidate),
         :ok <- definition_policy(policy),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(candidate.id, config),
         :ok <- run_step(config, :before_definition_prepare, candidate.id),
         :ok <- replace_definition(source, candidate, policy, ref, config),
         do: run_step(config, :after_definition_prepare, candidate.id)
  end

  @doc "Returns process-neutral Jido status for one stored Agent."
  @spec operation_status(AgentInput.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def operation_status(agent, opts) do
    with :ok <- AgentInput.validate(agent),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config) do
      case agent_status(ref, config) do
        %Status{} = status -> {:ok, public_status(status)}
        {:error, reason} -> unavailable(reason)
        other -> unavailable({:invalid_agent_status, other})
      end
    end
  end

  @doc "Submits one retained durable operation and returns only its turn ID."
  @spec submit_operation(AgentInput.t(), Signal.t(), String.t(), keyword()) ::
          {:ok, String.t()} | {:error, term()}
  def submit_operation(agent, signal, turn_id, opts) do
    with :ok <- AgentInput.validate(agent),
         :ok <- enabled_for_call(agent),
         :ok <- trusted_signal(signal),
         :ok <- valid_turn_id(turn_id),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config),
         :ok <- ensure_running(agent, ref, config) do
      runtime_result(config, fn _timeout ->
        submit_opts =
          config.call_opts
          |> Keyword.put(:result_handoff, true)
          |> Keyword.put(:turn_id, turn_id)

        case jido_operation(config, :submit, [ref, signal, submit_opts]) do
          %Pending{turn_id: ^turn_id} = pending ->
            with :ok <- Jido.AgentServer.abandon(pending), do: {:ok, turn_id}

          %Pending{} ->
            unavailable(:invalid_submitted_turn)

          {:error, reason} ->
            unavailable(reason)

          other ->
            unavailable({:invalid_submit_result, other})
        end
      end)
    end
  end

  @doc "Returns one exact retained durable result without activating its Agent."
  @spec operation_result(AgentInput.t(), String.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def operation_result(agent, turn_id, opts) do
    with :ok <- AgentInput.validate(agent),
         :ok <- valid_turn_id(turn_id),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config) do
      case runtime_result(config, fn _timeout ->
             jido_operation(config, :turn_result, [ref, turn_id])
           end) do
        {:ok, %TurnResult{turn_id: ^turn_id} = result} -> {:ok, public_turn_result(result)}
        {:ok, %TurnResult{}} -> unavailable(:invalid_turn_result)
        {:error, :not_found} -> {:error, :not_found}
        {:error, {:runtime_unavailable, _reason}} = error -> error
        {:error, reason} -> unavailable(reason)
        other -> unavailable({:invalid_turn_result, other})
      end
    end
  end

  @doc "Cancels one exact submitted operation."
  @spec cancel_operation(AgentInput.t(), String.t(), keyword()) :: :ok | {:error, term()}
  def cancel_operation(agent, turn_id, opts) do
    with :ok <- AgentInput.validate(agent),
         :ok <- valid_turn_id(turn_id),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config),
         :ok <- ensure_running(agent, ref, config) do
      config
      |> runtime_result(fn timeout ->
        jido_operation(config, :cancel_turn, [ref, turn_id, bounded_timeout(timeout)])
      end)
      |> normalize_runtime_result()
    end
  end

  @doc "Acknowledges one exact retained durable result."
  @spec acknowledge_operation_result(AgentInput.t(), String.t(), keyword()) ::
          :ok | {:error, term()}
  def acknowledge_operation_result(agent, turn_id, opts) do
    with :ok <- AgentInput.validate(agent),
         :ok <- valid_turn_id(turn_id),
         {:ok, config} <- config(opts),
         {:ok, ref} <- agent_ref(agent.id, config) do
      config
      |> runtime_result(fn _timeout ->
        jido_operation(config, :acknowledge_turn_result, [ref, turn_id])
      end)
      |> normalize_runtime_result()
    end
  end

  @doc "Returns the JSON-safe status of the Jidoka Agent pool."
  @spec status(keyword()) :: map() | {:error, term()}
  def status(opts) do
    with {:ok, config} <- config(opts),
         {:ok, agents} <- live_agents(config) do
      %{
        "status" => "ready",
        "ready" => true,
        "agents" => length(agents),
        "running_agents" => length(agents),
        "last_error" => nil
      }
    end
  end

  @doc false
  @spec ensure_chat_room(String.t(), module(), keyword()) :: :ok | {:error, term()}
  def ensure_chat_room(room_id, room_module, opts)
      when is_binary(room_id) and room_id != "" and is_atom(room_module) do
    with {:ok, config} <- config(opts),
         {:ok, ref} <- chat_room_ref(room_id, config),
         do: ensure_chat_room_running(ref, room_module, config)
  end

  def ensure_chat_room(_room_id, _room_module, _opts),
    do: unavailable(:invalid_chat_room)

  @doc false
  @spec call_chat_room(String.t(), Signal.t(), keyword()) ::
          {:ok, Jido.AgentServer.TurnResult.t()} | {:error, term()}
  def call_chat_room(room_id, signal, opts)
      when is_binary(room_id) and room_id != "" do
    with :ok <- trusted_signal(signal),
         {:ok, config} <- config(opts),
         {:ok, ref} <- chat_room_ref(room_id, config),
         :ok <- require_chat_room_running(ref, config) do
      config
      |> runtime_result(
        fn timeout ->
          jido_operation(config, :call, [
            ref,
            signal,
            Keyword.put(config.call_opts, :timeout, bounded_timeout(timeout))
          ])
        end,
        {:indeterminate, :call_timeout}
      )
      |> normalize_chat_call()
    end
  end

  def call_chat_room(_room_id, _signal, _opts),
    do: unavailable(:invalid_chat_room_call)

  defp validate_agent_set(agents) when is_list(agents) do
    with :ok <- validate_all_agents(agents),
         :ok <- validate_enabled_agents(agents),
         :ok <- validate_unique_ids(agents),
         do: {:ok, agents}
  end

  defp validate_agent_set(_agents),
    do: {:error, {:invalid_derived_agent, :expected_agent_list}}

  defp validate_all_agents(agents) do
    Enum.reduce_while(agents, :ok, fn agent, :ok ->
      case AgentInput.validate(agent) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp validate_enabled_agents(agents) do
    case Enum.find(agents, &(&1.enabled != true)) do
      nil -> :ok
      agent -> {:error, {:invalid_derived_agent, {:agent_not_enabled, agent.id}}}
    end
  end

  defp validate_unique_ids(agents) do
    duplicates =
      agents
      |> Enum.map(& &1.id)
      |> Enum.frequencies()
      |> Enum.filter(fn {_id, count} -> count > 1 end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    if duplicates == [],
      do: :ok,
      else: {:error, {:invalid_derived_agent, {:duplicate_agent_ids, duplicates}}}
  end

  defp config(opts) when is_list(opts) do
    if Keyword.keyword?(opts) do
      allowed = [:jido, :timeout, :on_step, :context]
      unknown = Keyword.keys(opts) -- allowed
      timeout = Keyword.get(opts, :timeout, @default_timeout)
      on_step = Keyword.get(opts, :on_step)
      jido = Keyword.get(opts, :jido, Jidoka.Jido)

      cond do
        unknown != [] ->
          unavailable({:invalid_runtime_options, Enum.sort(unknown)})

        not is_integer(timeout) or timeout <= 0 ->
          unavailable({:invalid_runtime_timeout, timeout})

        not is_nil(on_step) and not is_function(on_step, 2) ->
          unavailable(:invalid_runtime_step_callback)

        not pool_running?(jido) ->
          unavailable(:pool_not_running)

        true ->
          {:ok,
           %{
             jido: jido,
             deadline: System.monotonic_time(:millisecond) + timeout,
             on_step: on_step,
             call_opts: Keyword.take(opts, [:context])
           }}
      end
    else
      unavailable(:invalid_runtime_options)
    end
  end

  defp config(_opts), do: unavailable(:invalid_runtime_options)

  defp pool_running?(jido) when is_atom(jido) do
    is_pid(Process.whereis(jido))
  end

  defp pool_running?(_jido), do: false

  defp preflight(agents, config) do
    Enum.reduce_while(agents, :ok, fn agent, :ok ->
      result =
        with {:ok, ref} <- agent_ref(agent.id, config),
             do: require_durable_agent(agent, ref, config)

      case result do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp stop_unexpected(agents, config) do
    desired = MapSet.new(agents, & &1.id)

    with {:ok, agents} <- live_agents(config) do
      agents
      |> Enum.reject(fn {id, _pid} -> MapSet.member?(desired, id) end)
      |> Enum.reduce_while(:ok, fn {id, _pid}, :ok ->
        result =
          with :ok <- run_step(config, :before_agent_stop, id),
               {:ok, ref} <- agent_ref(id, config),
               :ok <- deactivate_ref(ref, config),
               do: run_step(config, :after_agent_stop, id)

        case result do
          :ok -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end
      end)
    end
  end

  defp start_eager(agents, config) do
    Enum.reduce_while(agents, :ok, fn
      %AgentInput{activation: :lazy}, :ok ->
        {:cont, :ok}

      %AgentInput{} = agent, :ok ->
        result =
          with :ok <- run_step(config, :before_agent_start, agent.id),
               {:ok, ref} <- agent_ref(agent.id, config),
               :ok <- activate_existing(agent, ref, config),
               do: run_step(config, :after_agent_start, agent.id)

        case result do
          :ok -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end
    end)
  end

  defp observe_valid(%AgentInput{enabled: false} = agent, config) do
    with {:ok, ref} <- agent_ref(agent.id, config) do
      case agent_status(ref, config) do
        %Status{residency: :active, ready?: true} ->
          observe_running(agent, ref, config)

        %Status{residency: :passivated} ->
          observation(:absent, false, false, nil, nil)

        %Status{} ->
          observation(:unavailable, true, false, nil, runtime_unavailable(:agent_not_ready))

        {:error, reason} ->
          observation(:unavailable, false, false, nil, runtime_unavailable(reason))
      end
    else
      {:error, reason} ->
        observation(:unavailable, false, false, nil, runtime_unavailable(reason))
    end
  end

  defp observe_valid(%AgentInput{} = agent, config) do
    with {:ok, ref} <- agent_ref(agent.id, config) do
      case agent_status(ref, config) do
        %Status{residency: :active, ready?: true} ->
          observe_running(agent, ref, config)

        %Status{residency: :passivated} ->
          observation(:hibernated, true, false, nil, nil)

        %Status{} ->
          observation(:unavailable, true, false, nil, runtime_unavailable(:agent_not_ready))

        {:error, reason} ->
          observation(:unavailable, false, false, nil, runtime_unavailable(reason))
      end
    else
      {:error, reason} -> observation(:unavailable, false, false, nil, reason)
    end
  end

  defp observe_running(agent, ref, config) do
    case runtime_result(config, fn timeout ->
           jido_operation(config, :agent, [ref, bounded_timeout(timeout)])
         end) do
      %Agent{} = live ->
        case matching_definition(live, agent) do
          :ok ->
            case live.state do
              %{data: state} when is_map(state) and not is_struct(state) ->
                observation(:running, true, true, state, nil)

              _other ->
                observation(
                  :unavailable,
                  true,
                  true,
                  nil,
                  runtime_unavailable(:invalid_live_agent)
                )
            end

          {:error, reason} ->
            observation(:unavailable, true, true, nil, reason)
        end

      {:error, reason} ->
        observation(:unavailable, true, false, nil, runtime_unavailable(reason))

      _other ->
        observation(:unavailable, true, false, nil, runtime_unavailable(:invalid_live_agent))
    end
  end

  defp ensure_running(agent, ref, config) do
    case agent_status(ref, config) do
      %Status{residency: :active, ready?: true, work_state: work_state}
      when work_state != :faulted ->
        exact_live_definition(agent, ref, config)

      %Status{work_state: :faulted} ->
        reconcile_faulted(agent, ref, config)

      %Status{} ->
        activate_existing(agent, ref, config)

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp create_or_confirm_agent(agent, ref, source, config) do
    case agent_status(ref, config) do
      %Status{} ->
        confirm_durable_agent(agent, ref, config)

      {:error, :not_found} ->
        create_durable_agent(agent, ref, source, config)

      {:error, reason} ->
        unavailable(reason)

      other ->
        unavailable({:invalid_durable_agent, other})
    end
  end

  defp create_durable_agent(agent, ref, source, config) do
    result =
      runtime_result(
        config,
        fn _timeout -> jido_operation(config, :create_agent, [ref, source, []]) end,
        {:indeterminate, :provision_timeout}
      )

    case result do
      {:ok, ^ref} -> :ok
      {:error, :conflict} -> confirm_durable_agent(agent, ref, config)
      {:error, reason} -> unavailable(reason)
      other -> unavailable({:invalid_provision_result, other})
    end
  end

  defp confirm_durable_agent(agent, ref, config) do
    case agent_status(ref, config) do
      %Status{residency: :passivated} ->
        with :ok <- activate_existing(agent, ref, config),
             do: deactivate_ref(ref, config)

      %Status{residency: :active, ready?: true} ->
        exact_live_definition(agent, ref, config)

      %Status{} ->
        unavailable(:agent_not_ready)

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp require_durable_agent(agent, ref, config) do
    case agent_status(ref, config) do
      %Status{lifecycle: :alive, residency: :active, ready?: true} ->
        exact_live_definition(agent, ref, config)

      %Status{lifecycle: :alive, residency: :passivated} ->
        :ok

      %Status{lifecycle: :alive} ->
        unavailable(:agent_not_ready)

      {:error, reason} ->
        unavailable(reason)

      other ->
        unavailable({:invalid_agent_status, other})
    end
  end

  defp activate_existing(agent, ref, config) do
    with result <-
           runtime_result(
             config,
             fn _timeout -> jido_operation(config, :activate_agent, [ref, []]) end,
             {:indeterminate, :activation_timeout}
           ),
         {:ok, _server} <- normalize_start(result),
         do: exact_live_definition(agent, ref, config)
  end

  defp reconcile_faulted(agent, ref, config) do
    with result <-
           runtime_result(
             config,
             fn _timeout -> jido_operation(config, :reconcile_agent, [ref, []]) end,
             {:indeterminate, :reconcile_timeout}
           ),
         {:ok, _server} <- normalize_start(result),
         do: exact_live_definition(agent, ref, config)
  end

  defp replace_definition(source, candidate, policy, ref, config) do
    result =
      runtime_result(
        config,
        fn _timeout ->
          jido_operation(config, :replace_agent, [
            ref,
            candidate.jido_definition,
            [expected: source.jido_definition, state_policy: policy]
          ])
        end,
        {:indeterminate, :definition_replace_timeout}
      )

    case result do
      {:ok, ^ref} -> :ok
      {:error, reason} -> unavailable(reason)
      other -> unavailable({:invalid_definition_replace_result, other})
    end
  end

  defp ensure_chat_room_running(ref, room_module, config) do
    case resolve(ref, config) do
      {:ok, _pid} ->
        :ok

      {:error, :recovering} ->
        await_ready(ref, config)

      {:error, :not_found} ->
        start_chat_room(ref, room_module, config)

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp start_chat_room(ref, room_module, config) do
    with result <-
           runtime_result(
             config,
             fn _timeout ->
               jido_operation(config, :start_agent, [
                 room_module,
                 [id: ref.id, partition: ref.partition, persistence: false, idle_policy: :stop]
               ])
             end,
             {:indeterminate, :start_timeout}
           ),
         {:ok, server} <- normalize_start(result),
         do: await_server_ready(server, config)
  end

  defp require_chat_room_running(ref, config) do
    case resolve(ref, config) do
      {:ok, _pid} -> :ok
      {:error, :recovering} -> await_ready(ref, config)
      {:error, reason} -> unavailable(reason)
    end
  end

  defp normalize_agent_source({:ok, %Agent{} = agent}), do: {:ok, agent}
  defp normalize_agent_source(%Agent{} = agent), do: {:ok, agent}
  defp normalize_agent_source({:error, reason}), do: unavailable(reason)

  defp normalize_start({:ok, pid}) when is_pid(pid), do: {:ok, pid}
  defp normalize_start({:error, {:already_started, pid}}) when is_pid(pid), do: {:ok, pid}
  defp normalize_start({:error, reason}), do: unavailable(reason)
  defp normalize_start(other), do: unavailable({:invalid_start_result, other})

  defp await_server_ready(server, config) do
    config
    |> runtime_result(
      fn timeout ->
        Jido.AgentServer.await_ready(server, bounded_timeout(timeout))
      end,
      {:indeterminate, :start_timeout}
    )
    |> normalize_runtime_result()
  end

  defp await_ready(ref, config) do
    case resolve(ref, config) do
      {:ok, _pid} ->
        :ok

      {:error, :recovering} ->
        with {:ok, remaining} <- remaining_timeout(config) do
          Process.sleep(min(remaining, 5))
          await_ready(ref, config)
        end

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp deactivate_ref(ref, config) do
    case agent_status(ref, config) do
      %Status{residency: :passivated} ->
        :ok

      %Status{} ->
        with :ok <-
               config
               |> runtime_result(
                 fn _timeout ->
                   jido_operation(config, :stop_agent, [
                     ref.id,
                     [partition: ref.partition]
                   ])
                 end,
                 {:indeterminate, :deactivation_timeout}
               )
               |> normalize_deactivate(),
             do: await_passivated(ref, config)

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp normalize_deactivate(:ok), do: :ok

  defp normalize_deactivate({:error, {:indeterminate, _operation}} = error),
    do: error

  defp normalize_deactivate({:error, reason}), do: unavailable(reason)
  defp normalize_deactivate(other), do: unavailable({:invalid_deactivation_result, other})

  defp await_passivated(ref, config) do
    case agent_status(ref, config) do
      %Status{residency: :passivated} ->
        :ok

      %Status{} ->
        retry_passivation(ref, config)

      {:error, reason} when reason in [:recovering, :passivating] ->
        retry_passivation(ref, config)

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp retry_passivation(ref, config) do
    with {:ok, remaining} <- remaining_timeout(config) do
      Process.sleep(min(remaining, 5))
      await_passivated(ref, config)
    end
  end

  defp normalize_call(
         {:ok, %Jido.AgentServer.TurnResult{status: :committed, reply: %Signal{data: data}}}
       )
       when is_map(data) and not is_struct(data), do: {:ok, data}

  defp normalize_call(
         {:ok, %Jido.AgentServer.TurnResult{status: :committed, reply: nil} = result}
       ),
       do: {:ok, {:read_committed_state, result}}

  defp normalize_call({:ok, %Jido.AgentServer.TurnResult{status: status, error: error}}),
    do: unavailable(error || {:turn_not_committed, status})

  defp normalize_call({:error, _reason} = error), do: normalize_runtime_result(error)
  defp normalize_call(_result), do: unavailable(:invalid_call_result)

  defp call_state(%Agent{state: %{data: data}})
       when is_map(data) and not is_struct(data), do: {:ok, data}

  defp call_state(_agent), do: unavailable(:invalid_call_state)

  defp normalize_chat_call({:ok, %Jido.AgentServer.TurnResult{status: :committed} = result}),
    do: {:ok, result}

  defp normalize_chat_call({:ok, %Jido.AgentServer.TurnResult{status: status, error: error}}),
    do: unavailable(error || {:turn_not_committed, status})

  defp normalize_chat_call({:error, _reason} = error), do: normalize_runtime_result(error)
  defp normalize_chat_call(_result), do: unavailable(:invalid_chat_call_result)

  defp normalize_runtime_result(:ok), do: :ok

  defp normalize_runtime_result({:error, {:indeterminate, _operation}} = error),
    do: error

  defp normalize_runtime_result({:error, {:runtime_unavailable, _reason}} = error),
    do: error

  defp normalize_runtime_result({:error, reason}), do: unavailable(reason)
  defp normalize_runtime_result(_result), do: unavailable(:invalid_runtime_result)

  defp dispatch_call(ref, signal, config) do
    config
    |> runtime_result(
      fn timeout ->
        jido_operation(config, :call, [
          ref,
          signal,
          Keyword.put(config.call_opts, :timeout, bounded_timeout(timeout))
        ])
      end,
      {:indeterminate, :call_timeout}
    )
    |> normalize_call()
    |> case do
      {:ok, {:read_committed_state, result}} ->
        snapshot =
          runtime_value(config, fn timeout ->
            jido_operation(config, :snapshot, [ref, bounded_timeout(timeout)])
          end)

        case snapshot do
          %Jido.AgentServer.Snapshot{
            agent_address: address,
            agent_activation_id: activation,
            agent_revision: revision,
            agent: agent
          }
          when address == result.agent_address and activation == result.agent_activation_id and
                 revision == result.agent_revision ->
            call_state(agent)

          _other ->
            unavailable(:committed_result_unavailable)
        end

      result ->
        result
    end
  end

  defp exact_live_definition(agent, ref, config) do
    case resolve(ref, config) do
      {:error, :not_found} ->
        unavailable(:agent_not_running)

      {:error, reason} ->
        unavailable(reason)

      {:ok, _pid} ->
        case runtime_result(config, fn timeout ->
               jido_operation(config, :agent, [ref, bounded_timeout(timeout)])
             end) do
          %Agent{} = live -> matching_definition(live, agent)
          {:error, reason} -> unavailable(reason)
          other -> unavailable({:invalid_live_agent, other})
        end
    end
  end

  defp live_definition_if_present(agent, ref, config) do
    case resolve(ref, config) do
      {:error, :not_found} -> :ok
      {:error, reason} -> unavailable(reason)
      {:ok, _pid} -> exact_live_definition(agent, ref, config)
    end
  end

  defp matching_definition(%Agent{} = live, agent) do
    definition = Agent.definition(live)
    expected = agent.jido_definition

    cond do
      %{definition | initial_state: %{}} !== %{expected | initial_state: %{}} ->
        {:error, {:agent_definition_conflict, agent.id}}

      definition.initial_state !== expected.initial_state ->
        {:error, {:agent_initial_state_conflict, agent.id}}

      true ->
        :ok
    end
  end

  defp live_agents(config) do
    case runtime_value(config, fn _timeout -> jido_operation(config, :list_agents, []) end) do
      agents when is_list(agents) -> {:ok, agents}
      {:error, reason} -> unavailable(reason)
      other -> unavailable({:invalid_agent_list, other})
    end
  end

  defp agent_ref(id, config) do
    case jido_operation(config, :agent_address, [id]) do
      {:ok, ref} -> {:ok, ref}
      {:error, reason} -> unavailable(reason)
    end
  end

  defp chat_room_ref(id, config) do
    case jido_operation(config, :agent_address, [id, [partition: @chat_partition]]) do
      {:ok, ref} -> {:ok, ref}
      {:error, reason} -> unavailable(reason)
    end
  end

  defp resolve(ref, config) do
    runtime_value(config, fn _timeout -> jido_operation(config, :resolve_agent, [ref]) end)
  end

  defp agent_status(ref, config) do
    runtime_value(config, fn timeout ->
      jido_operation(config, :status, [ref, bounded_timeout(timeout)])
    end)
  end

  defp jido_operation(%{jido: jido}, :snapshot, [address, timeout]) do
    if function_exported?(jido, :snapshot, 2) do
      jido.snapshot(address, timeout)
    else
      with {:ok, pid} <- Jido.resolve_agent(jido, address) do
        Jido.AgentServer.snapshot(pid, timeout)
      end
    end
  end

  defp jido_operation(%{jido: jido}, :agent, [address, timeout]) do
    if function_exported?(jido, :agent, 2) do
      jido.agent(address, timeout)
    else
      with {:ok, pid} <- Jido.resolve_agent(jido, address),
           %Jido.AgentServer.Snapshot{agent: agent} <- Jido.AgentServer.snapshot(pid, timeout) do
        agent
      end
    end
  end

  defp jido_operation(%{jido: jido}, operation, args) do
    if function_exported?(jido, operation, length(args)) do
      apply(jido, operation, args)
    else
      apply(Jido, operation, [jido | args])
    end
  end

  defp enabled_for_call(%AgentInput{enabled: true}), do: :ok
  defp enabled_for_call(%AgentInput{id: id}), do: {:error, {:agent_pending, id}}

  defp enabled_for_lifecycle(%AgentInput{enabled: true}), do: :ok
  defp enabled_for_lifecycle(%AgentInput{}), do: {:error, :agent_must_be_enabled}

  defp valid_turn_id(turn_id) when is_binary(turn_id) and byte_size(turn_id) > 0, do: :ok
  defp valid_turn_id(_turn_id), do: unavailable(:invalid_turn_id)

  defp trusted_signal(%Signal{}), do: :ok
  defp trusted_signal(_signal), do: unavailable(:invalid_signal)

  defp definition_identity(%AgentInput{id: id}, %AgentInput{id: id}), do: :ok
  defp definition_identity(_source, _candidate), do: {:error, :agent_identity_mismatch}

  defp definition_policy(policy) when policy in [:preserve, :reset], do: :ok

  defp definition_policy(policy),
    do: {:error, {:unsupported_agent_state_policy, policy}}

  defp run_step(%{on_step: nil}, _step, _id), do: :ok

  defp run_step(%{on_step: callback}, step, id) do
    case callback.(step, id) do
      :ok -> :ok
      {:error, _reason} = error -> error
      other -> unavailable({:invalid_runtime_step_result, step, other})
    end
  rescue
    exception -> unavailable({:runtime_step_exception, step, exception})
  catch
    kind, reason -> unavailable({:runtime_step_failure, step, kind, reason})
  end

  defp runtime_result(config, operation, timeout_reason \\ :timeout) do
    with {:ok, timeout} <- remaining_timeout(config) do
      task =
        Task.Supervisor.async_nolink(
          Jidoka.RuntimeTaskSupervisor,
          fn -> invoke_runtime(operation, timeout, timeout_reason) end
        )

      case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
        {:ok, result} -> result
        {:exit, reason} -> unavailable(reason)
        nil -> timeout_error(timeout_reason)
      end
    end
  rescue
    _exception -> unavailable(:runtime_exception)
  catch
    :exit, reason -> unavailable(reason)
    kind, reason -> unavailable({kind, reason})
  end

  defp invoke_runtime(operation, timeout, timeout_reason) do
    operation.(timeout)
  rescue
    _exception -> unavailable(:runtime_exception)
  catch
    :exit, reason -> runtime_exit(reason, timeout_reason)
    kind, reason -> unavailable({kind, reason})
  end

  defp runtime_exit(reason, timeout_reason) do
    if timeout_exit?(reason), do: timeout_error(timeout_reason), else: unavailable(reason)
  end

  defp timeout_exit?(:timeout), do: true
  defp timeout_exit?({:timeout, _details}), do: true
  defp timeout_exit?({reason, _details}), do: timeout_exit?(reason)
  defp timeout_exit?(_reason), do: false

  defp runtime_value(config, operation) do
    case runtime_result(config, fn timeout -> {:ok, operation.(timeout)} end) do
      {:ok, value} -> value
      {:error, _reason} = error -> error
    end
  end

  defp remaining_timeout(config) do
    case config.deadline - System.monotonic_time(:millisecond) do
      remaining when remaining > 0 -> {:ok, remaining}
      _expired -> unavailable(:timeout)
    end
  end

  defp bounded_timeout(timeout), do: max(timeout - 10, 1)

  defp timeout_error({:indeterminate, _operation} = reason), do: {:error, reason}
  defp timeout_error(reason), do: unavailable(reason)

  defp observation(lifecycle, materialized, running, state, error) do
    %{
      lifecycle: lifecycle,
      materialized: materialized,
      running: running,
      state: state,
      error: error
    }
  end

  defp public_status(%Status{} = status) do
    %{
      "lifecycle" => Atom.to_string(status.lifecycle),
      "work_state" => Atom.to_string(status.work_state),
      "residency" => Atom.to_string(status.residency),
      "ready" => status.ready?,
      "durability" => Atom.to_string(status.durability),
      "agent_revision" => status.agent_revision,
      "persistence_revision" => status.persistence_revision,
      "admission" => Atom.to_string(status.admission),
      "queue_depth" => status.queue_depth,
      "active_turn_id" => status.active_turn_id,
      "effects" => Atom.to_string(status.effects)
    }
  end

  defp public_turn_result(%TurnResult{} = result) do
    %{
      "turn_id" => result.turn_id,
      "status" => Atom.to_string(result.status),
      "durability" => Atom.to_string(result.durability),
      "agent_revision" => result.agent_revision,
      "persistence_revision" => result.persistence_revision,
      "completed_at_ms" => result.completed_at,
      "reply" => public_reply(result.reply),
      "error" => public_result_error(result.error),
      "effects" => Atom.to_string(result.effects)
    }
  end

  defp public_reply(%Signal{} = signal), do: SignalCodec.to_map(signal)
  defp public_reply(nil), do: nil

  defp public_result_error(nil), do: nil
  defp public_result_error(error), do: SignalCodec.boundary_value(error)

  defp unavailable(reason), do: {:error, runtime_unavailable(reason)}

  defp runtime_unavailable({:runtime_unavailable, reason}),
    do: {:runtime_unavailable, public_runtime_reason(reason)}

  defp runtime_unavailable(reason),
    do: {:runtime_unavailable, public_runtime_reason(reason)}

  defp public_runtime_reason(value)
       when is_atom(value) or is_binary(value) or is_number(value) or is_boolean(value) or
              is_nil(value),
       do: value

  defp public_runtime_reason(value) when is_tuple(value) do
    value
    |> Tuple.to_list()
    |> Enum.map(&public_runtime_reason/1)
    |> List.to_tuple()
  end

  defp public_runtime_reason(value) when is_list(value),
    do: Enum.map(value, &public_runtime_reason/1)

  defp public_runtime_reason(_value), do: :runtime_failure
end
