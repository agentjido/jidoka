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

  alias Jido.{Agent, Persistence, Signal}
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
         do: hibernate_ref(ref, config)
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
         :ok <- require_inactive(ref, config),
         :ok <- run_step(config, :before_definition_prepare, candidate.id),
         :ok <- prepare_checkpoint(source, candidate, policy, config),
         do: run_step(config, :after_definition_prepare, candidate.id)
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
             do: exact_stored_or_live_definition(agent, ref, config)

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
               :ok <- hibernate_ref(ref, config),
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
               :ok <- ensure_running(agent, ref, config),
               do: run_step(config, :after_agent_start, agent.id)

        case result do
          :ok -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end
    end)
  end

  defp observe_valid(%AgentInput{enabled: false} = agent, config) do
    with {:ok, ref} <- agent_ref(agent.id, config) do
      case resolve(ref, config) do
        {:ok, _pid} ->
          observe_running(agent, ref, config)

        {:error, :not_found} ->
          observation(:absent, false, false, nil, nil)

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
      case resolve(ref, config) do
        {:ok, _pid} ->
          observe_running(agent, ref, config)

        {:error, :not_found} ->
          observe_inactive(agent, config)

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

  defp observe_inactive(agent, config) do
    case checkpoint(agent, config) do
      {:ok, saved, _revision} ->
        case matching_definition(saved, agent) do
          :ok -> observation(:hibernated, true, false, nil, nil)
          {:error, reason} -> observation(:unavailable, true, false, nil, reason)
        end

      {:error, :not_found} ->
        observation(:dormant, true, false, nil, nil)

      {:error, :persistence_not_configured} ->
        observation(:dormant, true, false, nil, nil)

      {:error, reason} ->
        observation(:unavailable, false, false, nil, runtime_unavailable(reason))
    end
  end

  defp ensure_running(agent, ref, config) do
    case resolve(ref, config) do
      {:ok, _pid} ->
        exact_live_definition(agent, ref, config)

      {:error, :recovering} ->
        with :ok <- await_ready(ref, config), do: exact_live_definition(agent, ref, config)

      {:error, :not_found} ->
        start_inactive(agent, ref, config)

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp start_inactive(agent, ref, config) do
    case checkpoint(agent, config) do
      {:ok, saved, _revision} ->
        with :ok <- matching_definition(saved, agent),
             do: start_agent(agent, ref, :restore, config)

      {:error, :not_found} ->
        start_agent(agent, ref, :create, config)

      {:error, :persistence_not_configured} ->
        start_agent(agent, ref, :create, config)

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp create_or_confirm_agent(agent, ref, source, config) do
    case durable_agent(ref, config) do
      {:ok, %Agent{} = saved, _persistence_revision, _agent_revision, _turn} ->
        matching_definition(saved, agent)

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
    case durable_agent(ref, config) do
      {:ok, %Agent{} = saved, _persistence_revision, _agent_revision, _turn} ->
        matching_definition(saved, agent)

      {:error, reason} ->
        unavailable(reason)

      other ->
        unavailable({:invalid_durable_agent, other})
    end
  end

  defp durable_agent(ref, %{jido: jido}) do
    if function_exported?(jido, :durable_agent, 1) do
      jido.durable_agent(ref)
    else
      Persistence.load_agent_address(jido, ref, instance: jido)
    end
  end

  defp start_agent(agent, ref, mode, config) do
    source =
      case mode do
        :restore -> agent.jido_definition
        :create -> Agent.instantiate(agent.jido_definition, id: agent.id)
      end

    with {:ok, source} <- normalize_agent_source(source),
         result <-
           runtime_result(
             config,
             fn _timeout ->
               jido_operation(config, :start_agent, [
                 source,
                 [
                   id: ref.id,
                   partition: ref.partition,
                   persistence: :inherit,
                   persistence_mode: mode
                 ]
               ])
             end,
             {:indeterminate, :start_timeout}
           ),
         {:ok, server} <- normalize_start(result),
         :ok <- await_server_ready(server, config),
         do: exact_live_definition(agent, ref, config)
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

  defp hibernate_ref(ref, config) do
    case resolve(ref, config) do
      {:error, :not_found} ->
        :ok

      {:error, reason} ->
        unavailable(reason)

      {:ok, _pid} ->
        config
        |> runtime_result(
          fn timeout ->
            jido_operation(config, :hibernate_agent, [
              ref,
              [timeout: bounded_timeout(timeout)]
            ])
          end,
          {:indeterminate, :hibernate_timeout}
        )
        |> normalize_hibernate()
    end
  end

  defp normalize_hibernate(:ok), do: :ok

  defp normalize_hibernate({:error, %{reason: reason, resumable?: false}}),
    do: unavailable({:indeterminate, reason})

  defp normalize_hibernate({:error, %{reason: reason}}), do: unavailable(reason)
  defp normalize_hibernate({:error, reason}), do: unavailable(reason)
  defp normalize_hibernate(other), do: unavailable({:invalid_hibernate_result, other})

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

  defp exact_stored_or_live_definition(agent, ref, config) do
    case resolve(ref, config) do
      {:ok, _pid} ->
        exact_live_definition(agent, ref, config)

      {:error, :not_found} ->
        case checkpoint(agent, config) do
          {:ok, saved, _revision} -> matching_definition(saved, agent)
          {:error, reason} when reason in [:not_found, :persistence_not_configured] -> :ok
          {:error, reason} -> unavailable(reason)
        end

      {:error, reason} ->
        unavailable(reason)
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

  defp prepare_checkpoint(source, candidate, policy, config) do
    case checkpoint(source, config) do
      {:error, reason} when reason in [:not_found, :persistence_not_configured] ->
        :ok

      {:error, reason} ->
        unavailable(reason)

      {:ok, saved, revision} ->
        case matching_definition(saved, candidate) do
          :ok when policy == :preserve ->
            :ok

          :ok ->
            with {:ok, replacement} <- replacement_agent(saved, candidate, :reset) do
              if saved.state == replacement.state,
                do: :ok,
                else: save_replacement(replacement, revision, config)
            end

          {:error, _candidate_mismatch} ->
            with :ok <- matching_definition(saved, source),
                 {:ok, replacement} <- replacement_agent(saved, candidate, policy),
                 do: save_replacement(replacement, revision, config)
        end
    end
  end

  defp save_replacement(replacement, revision, config) do
    runtime_result(
      config,
      fn _timeout ->
        Persistence.save_agent(config.jido, replacement,
          revision: revision + 1,
          expected_revision: revision,
          reason: :definition_update
        )
      end,
      {:indeterminate, :checkpoint_save_timeout}
    )
  end

  defp replacement_agent(saved, candidate, :preserve) do
    candidate.jido_definition
    |> Agent.instantiate(id: candidate.id, state: saved.state)
    |> normalize_agent_source()
  end

  defp replacement_agent(_saved, candidate, :reset) do
    candidate.jido_definition
    |> Agent.instantiate(id: candidate.id)
    |> normalize_agent_source()
  end

  defp checkpoint(agent, config) do
    runtime_result(config, fn _timeout ->
      Persistence.load_agent_with_revision(
        config.jido,
        agent.jido_definition.module,
        agent.id
      )
    end)
  end

  defp require_inactive(ref, config) do
    case resolve(ref, config) do
      {:error, :not_found} -> :ok
      {:ok, _pid} -> {:error, :agent_must_be_inactive}
      {:error, reason} -> unavailable(reason)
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

  defp jido_operation(%{jido: jido} = config, :hibernate_agent, [address, opts]) do
    if function_exported?(jido, :hibernate_agent, 2) do
      jido.hibernate_agent(address, opts)
    else
      with {:ok, pid} <- Jido.resolve_agent(jido, address),
           {:ok, _status} <-
             Jido.AgentServer.quiesce(pid, active: :finish, timeout: opts[:timeout]),
           :ok <- verify_durable_snapshot(pid, address, config),
           {:ok, timeout} <- remaining_timeout(config),
           {:ok, _snapshot} <- Jido.AgentServer.stop(pid, :shutdown, bounded_timeout(timeout)) do
        :ok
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

  defp verify_durable_snapshot(pid, address, config) do
    with {:ok, timeout} <- remaining_timeout(config),
         %Jido.AgentServer.Snapshot{
           agent: agent,
           durability: :durable,
           persistence_revision: revision
         } <-
           Jido.AgentServer.snapshot(pid, bounded_timeout(timeout)),
         {:ok, saved, ^revision} <-
           Persistence.load_agent_with_revision(
             config.jido,
             agent.module,
             address.id,
             partition: address.partition
           ),
         true <- saved === agent do
      :ok
    else
      {:error, _reason} = error -> error
      _other -> {:error, :checkpoint_snapshot_mismatch}
    end
  end

  defp enabled_for_call(%AgentInput{enabled: true}), do: :ok
  defp enabled_for_call(%AgentInput{id: id}), do: {:error, {:agent_pending, id}}

  defp enabled_for_lifecycle(%AgentInput{enabled: true}), do: :ok
  defp enabled_for_lifecycle(%AgentInput{}), do: {:error, :agent_must_be_enabled}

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
