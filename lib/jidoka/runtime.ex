defmodule Jidoka.Runtime do
  @moduledoc """
  Owns Jidoka Agent pool lifecycle, calls, and live inspection.

  The selected `Jido` instance supplies one DynamicSupervisor and one unique
  Registry. This module is a stateless product boundary over that pool. It
  accepts only derived Actor values and does not read Actor persistence.
  """

  alias Jido.{Agent, Persistence, Signal}
  alias Jidoka.Actors.DerivedActor

  @default_timeout 60_000

  @type observation :: %{
          required(:lifecycle) => :absent | :dormant | :hibernated | :running | :unavailable,
          required(:materialized) => boolean(),
          required(:running) => boolean(),
          required(:state) => map() | nil,
          required(:error) => term() | nil
        }

  @doc "Reconciles one complete set of enabled Actors with the Agent pool."
  @spec reconcile([DerivedActor.t()], keyword()) :: :ok | {:error, term()}
  def reconcile(actors, opts \\ []) do
    with {:ok, actors} <- validate_actor_set(actors),
         {:ok, config} <- config(opts),
         :ok <- preflight(actors, config),
         :ok <- stop_unexpected(actors, config),
         do: start_eager(actors, config)
  end

  @doc "Returns current process, state, and persistence data for one Actor."
  @spec observe(DerivedActor.t(), keyword()) :: observation() | {:error, term()}
  def observe(actor, opts) do
    with :ok <- DerivedActor.validate(actor),
         {:ok, config} <- config(opts) do
      observe_valid(actor, config)
    end
  end

  @doc "Starts or restores one enabled Actor, then calls it through its stable Agent Ref."
  @spec call(DerivedActor.t(), Signal.t(), keyword()) :: term()
  def call(actor, signal, opts) do
    with :ok <- DerivedActor.validate(actor),
         :ok <- enabled_for_call(actor),
         :ok <- trusted_signal(signal),
         {:ok, config} <- config(opts),
         {:ok, ref} <- actor_ref(actor.id, config),
         :ok <- ensure_running(actor, ref, config),
         do: dispatch_call(ref, signal, config)
  end

  @doc "Calls one enabled Actor only if its exact definition is already live."
  @spec dispatch(DerivedActor.t(), Signal.t(), keyword()) :: term()
  def dispatch(actor, signal, opts) do
    with :ok <- DerivedActor.validate(actor),
         :ok <- enabled_for_call(actor),
         :ok <- trusted_signal(signal),
         {:ok, config} <- config(opts),
         {:ok, ref} <- actor_ref(actor.id, config),
         :ok <- exact_live_definition(actor, ref, config),
         do: dispatch_call(ref, signal, config)
  end

  @doc "Starts or restores one enabled Actor without sending work to it."
  @spec materialize(DerivedActor.t(), keyword()) :: :ok | {:error, term()}
  def materialize(actor, opts) do
    with :ok <- DerivedActor.validate(actor),
         :ok <- enabled_for_lifecycle(actor),
         {:ok, config} <- config(opts),
         {:ok, ref} <- actor_ref(actor.id, config),
         :ok <- run_step(config, :before_agent_materialize, actor.id),
         :ok <- ensure_running(actor, ref, config),
         do: run_step(config, :after_agent_materialize, actor.id)
  end

  @doc "Persists and stops one enabled Actor."
  @spec hibernate(DerivedActor.t(), keyword()) :: :ok | {:error, term()}
  def hibernate(actor, opts) do
    with :ok <- DerivedActor.validate(actor),
         :ok <- enabled_for_lifecycle(actor),
         {:ok, config} <- config(opts),
         {:ok, ref} <- actor_ref(actor.id, config),
         :ok <- live_definition_if_present(actor, ref, config),
         do: hibernate_ref(ref, config)
  end

  @doc "Starts or restores one enabled Actor."
  @spec thaw(DerivedActor.t(), keyword()) :: :ok | {:error, term()}
  def thaw(actor, opts) do
    with :ok <- DerivedActor.validate(actor),
         :ok <- enabled_for_lifecycle(actor),
         {:ok, config} <- config(opts),
         {:ok, ref} <- actor_ref(actor.id, config),
         do: ensure_running(actor, ref, config)
  end

  @doc "Validates or resets one inactive Actor checkpoint for a candidate definition."
  @spec prepare_definition(
          DerivedActor.t(),
          DerivedActor.t(),
          :preserve | :reset,
          keyword()
        ) :: :ok | {:error, term()}
  def prepare_definition(source, candidate, policy, opts) do
    with :ok <- DerivedActor.validate(source),
         :ok <- DerivedActor.validate(candidate),
         :ok <- definition_identity(source, candidate),
         :ok <- definition_policy(policy),
         {:ok, config} <- config(opts),
         {:ok, ref} <- actor_ref(candidate.id, config),
         :ok <- require_inactive(ref, config),
         :ok <- run_step(config, :before_definition_prepare, candidate.id),
         :ok <- prepare_checkpoint(source, candidate, policy, config),
         do: run_step(config, :after_definition_prepare, candidate.id)
  end

  @doc "Returns the JSON-safe status of the Jidoka Agent pool."
  @spec status(keyword()) :: map() | {:error, term()}
  def status(opts) do
    with {:ok, config} <- config(opts),
         agents when is_list(agents) <-
           runtime_value(config, fn _timeout -> config.jido.list_agents() end) do
      %{
        "status" => "ready",
        "ready" => true,
        "actors" => length(agents),
        "running_actors" => length(agents),
        "last_error" => nil
      }
    end
  end

  defp validate_actor_set(actors) when is_list(actors) do
    with :ok <- validate_all_actors(actors),
         :ok <- validate_enabled_actors(actors),
         :ok <- validate_unique_ids(actors),
         do: {:ok, actors}
  end

  defp validate_actor_set(_actors),
    do: {:error, {:invalid_derived_actor, :expected_actor_list}}

  defp validate_all_actors(actors) do
    Enum.reduce_while(actors, :ok, fn actor, :ok ->
      case DerivedActor.validate(actor) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp validate_enabled_actors(actors) do
    case Enum.find(actors, &(&1.enabled != true)) do
      nil -> :ok
      actor -> {:error, {:invalid_derived_actor, {:actor_not_enabled, actor.id}}}
    end
  end

  defp validate_unique_ids(actors) do
    duplicates =
      actors
      |> Enum.map(& &1.id)
      |> Enum.frequencies()
      |> Enum.filter(fn {_id, count} -> count > 1 end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    if duplicates == [],
      do: :ok,
      else: {:error, {:invalid_derived_actor, {:duplicate_actor_ids, duplicates}}}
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
    is_pid(Process.whereis(jido)) and
      is_pid(Process.whereis(Jido.registry_name(jido))) and
      is_pid(Process.whereis(Jido.agent_supervisor_name(jido)))
  end

  defp pool_running?(_jido), do: false

  defp preflight(actors, config) do
    Enum.reduce_while(actors, :ok, fn actor, :ok ->
      result =
        with {:ok, ref} <- actor_ref(actor.id, config),
             do: exact_stored_or_live_definition(actor, ref, config)

      case result do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp stop_unexpected(actors, config) do
    desired = MapSet.new(actors, & &1.id)

    with {:ok, agents} <- live_agents(config) do
      agents
      |> Enum.reject(fn {id, _pid} -> MapSet.member?(desired, id) end)
      |> Enum.reduce_while(:ok, fn {id, _pid}, :ok ->
        result =
          with :ok <- run_step(config, :before_agent_stop, id),
               {:ok, ref} <- actor_ref(id, config),
               :ok <- hibernate_ref(ref, config),
               do: run_step(config, :after_agent_stop, id)

        case result do
          :ok -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end
      end)
    end
  end

  defp start_eager(actors, config) do
    Enum.reduce_while(actors, :ok, fn
      %DerivedActor{activation: :lazy}, :ok ->
        {:cont, :ok}

      %DerivedActor{} = actor, :ok ->
        result =
          with :ok <- run_step(config, :before_agent_start, actor.id),
               {:ok, ref} <- actor_ref(actor.id, config),
               :ok <- ensure_running(actor, ref, config),
               do: run_step(config, :after_agent_start, actor.id)

        case result do
          :ok -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end
    end)
  end

  defp observe_valid(%DerivedActor{enabled: false} = actor, config) do
    with {:ok, ref} <- actor_ref(actor.id, config) do
      case resolve(ref, config) do
        {:ok, _pid} -> observe_running(actor, ref, config)
        {:error, :not_found} -> observation(:absent, false, false, nil, nil)
        {:error, reason} -> observation(:unavailable, false, false, nil, reason)
      end
    else
      {:error, reason} -> observation(:unavailable, false, false, nil, reason)
    end
  end

  defp observe_valid(%DerivedActor{} = actor, config) do
    with {:ok, ref} <- actor_ref(actor.id, config) do
      case resolve(ref, config) do
        {:ok, _pid} ->
          observe_running(actor, ref, config)

        {:error, :not_found} ->
          observe_inactive(actor, config)

        {:error, reason} ->
          observation(:unavailable, false, false, nil, runtime_unavailable(reason))
      end
    else
      {:error, reason} -> observation(:unavailable, false, false, nil, reason)
    end
  end

  defp observe_running(actor, ref, config) do
    case runtime_result(config, fn timeout -> config.jido.agent(ref, bounded_timeout(timeout)) end) do
      %Agent{} = live ->
        case matching_definition(live, actor) do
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
                  runtime_unavailable(:invalid_live_actor)
                )
            end

          {:error, reason} ->
            observation(:unavailable, true, true, nil, reason)
        end

      {:error, reason} ->
        observation(:unavailable, true, false, nil, reason)

      _other ->
        observation(:unavailable, true, false, nil, runtime_unavailable(:invalid_live_actor))
    end
  end

  defp observe_inactive(actor, config) do
    case checkpoint(actor, config) do
      {:ok, saved, _revision} ->
        case matching_definition(saved, actor) do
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

  defp ensure_running(actor, ref, config) do
    case resolve(ref, config) do
      {:ok, _pid} ->
        exact_live_definition(actor, ref, config)

      {:error, :recovering} ->
        with :ok <- await_ready(ref, config), do: exact_live_definition(actor, ref, config)

      {:error, :not_found} ->
        start_inactive(actor, ref, config)

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp start_inactive(actor, ref, config) do
    case checkpoint(actor, config) do
      {:ok, saved, _revision} ->
        with :ok <- matching_definition(saved, actor),
             do: start_agent(actor, ref, :restore, config)

      {:error, :not_found} ->
        start_agent(actor, ref, :create, config)

      {:error, :persistence_not_configured} ->
        start_agent(actor, ref, :create, config)

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp start_agent(actor, ref, mode, config) do
    source =
      case mode do
        :restore -> actor.jido_definition
        :create -> Agent.instantiate(actor.jido_definition, id: actor.id)
      end

    with {:ok, source} <- normalize_agent_source(source),
         result <-
           runtime_result(
             config,
             fn _timeout ->
               config.jido.start_agent_ref(ref, source,
                 persistence: :inherit,
                 persistence_mode: mode
               )
             end,
             {:indeterminate, :start_timeout}
           ),
         {:ok, server} <- normalize_start(result),
         :ok <- await_server_ready(server, config),
         do: exact_live_definition(actor, ref, config)
  end

  defp normalize_agent_source({:ok, %Agent{} = agent}), do: {:ok, agent}
  defp normalize_agent_source(%Agent{} = agent), do: {:ok, agent}
  defp normalize_agent_source({:error, reason}), do: unavailable(reason)

  defp normalize_start({:ok, pid}) when is_pid(pid), do: {:ok, pid}
  defp normalize_start({:error, {:already_started, pid}}) when is_pid(pid), do: {:ok, pid}
  defp normalize_start({:error, reason}), do: unavailable(reason)
  defp normalize_start(other), do: unavailable({:invalid_start_result, other})

  defp await_server_ready(server, config) do
    runtime_result(
      config,
      fn timeout ->
        Jido.AgentServer.await_ready(server, bounded_timeout(timeout))
      end,
      {:indeterminate, :start_timeout}
    )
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
            config.jido.hibernate_ref(ref, timeout: bounded_timeout(timeout))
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

  defp normalize_call({:ok, %Agent{} = agent, directives}) do
    case Enum.find(directives, &match?(%Jido.Agent.Directive.Reply{}, &1)) do
      %Jido.Agent.Directive.Reply{signal: %{data: data}} -> {:ok, data}
      nil -> {:ok, agent}
    end
  end

  defp normalize_call(result), do: result

  defp dispatch_call(ref, signal, config) do
    config
    |> runtime_result(
      fn timeout ->
        config.jido.call(
          ref,
          signal,
          Keyword.put(config.call_opts, :timeout, bounded_timeout(timeout))
        )
      end,
      {:indeterminate, :call_timeout}
    )
    |> normalize_call()
  end

  defp exact_stored_or_live_definition(actor, ref, config) do
    case resolve(ref, config) do
      {:ok, _pid} ->
        exact_live_definition(actor, ref, config)

      {:error, :not_found} ->
        case checkpoint(actor, config) do
          {:ok, saved, _revision} -> matching_definition(saved, actor)
          {:error, reason} when reason in [:not_found, :persistence_not_configured] -> :ok
          {:error, reason} -> unavailable(reason)
        end

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp exact_live_definition(actor, ref, config) do
    case resolve(ref, config) do
      {:error, :not_found} ->
        unavailable(:actor_not_running)

      {:error, reason} ->
        unavailable(reason)

      {:ok, _pid} ->
        case runtime_result(config, fn timeout ->
               config.jido.agent(ref, bounded_timeout(timeout))
             end) do
          %Agent{} = live -> matching_definition(live, actor)
          {:error, reason} -> {:error, reason}
          other -> unavailable({:invalid_live_actor, other})
        end
    end
  end

  defp live_definition_if_present(actor, ref, config) do
    case resolve(ref, config) do
      {:error, :not_found} -> :ok
      {:error, reason} -> unavailable(reason)
      {:ok, _pid} -> exact_live_definition(actor, ref, config)
    end
  end

  defp matching_definition(%Agent{} = live, actor) do
    definition = Agent.definition(live)
    expected = actor.jido_definition

    cond do
      %{definition | initial_state: %{}} !== %{expected | initial_state: %{}} ->
        {:error, {:actor_definition_conflict, actor.id}}

      definition.initial_state !== expected.initial_state ->
        {:error, {:actor_initial_state_conflict, actor.id}}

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

  defp checkpoint(actor, config) do
    runtime_result(config, fn _timeout ->
      Persistence.load_agent_with_revision(
        config.jido,
        actor.jido_definition.module,
        actor.id
      )
    end)
  end

  defp require_inactive(ref, config) do
    case resolve(ref, config) do
      {:error, :not_found} -> :ok
      {:ok, _pid} -> {:error, :actor_must_be_inactive}
      {:error, reason} -> unavailable(reason)
    end
  end

  defp live_agents(config) do
    case runtime_value(config, fn _timeout -> config.jido.list_agents() end) do
      agents when is_list(agents) -> {:ok, agents}
      {:error, reason} -> unavailable(reason)
      other -> unavailable({:invalid_agent_list, other})
    end
  end

  defp actor_ref(id, config) do
    case config.jido.agent_ref(id) do
      {:ok, ref} -> {:ok, ref}
      {:error, reason} -> unavailable(reason)
    end
  end

  defp resolve(ref, config) do
    runtime_value(config, fn _timeout -> config.jido.resolve_agent(ref) end)
  end

  defp enabled_for_call(%DerivedActor{enabled: true}), do: :ok
  defp enabled_for_call(%DerivedActor{id: id}), do: {:error, {:actor_pending, id}}

  defp enabled_for_lifecycle(%DerivedActor{enabled: true}), do: :ok
  defp enabled_for_lifecycle(%DerivedActor{}), do: {:error, :actor_must_be_enabled}

  defp trusted_signal(%Signal{}), do: :ok
  defp trusted_signal(_signal), do: unavailable(:invalid_signal)

  defp definition_identity(%DerivedActor{id: id}, %DerivedActor{id: id}), do: :ok
  defp definition_identity(_source, _candidate), do: {:error, :actor_identity_mismatch}

  defp definition_policy(policy) when policy in [:preserve, :reset], do: :ok

  defp definition_policy(policy),
    do: {:error, {:unsupported_actor_state_policy, policy}}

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
    exception -> unavailable(exception)
  catch
    :exit, reason -> unavailable(reason)
    kind, reason -> unavailable({kind, reason})
  end

  defp invoke_runtime(operation, timeout, timeout_reason) do
    operation.(timeout)
  rescue
    exception -> unavailable(exception)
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
  defp runtime_unavailable({:runtime_unavailable, _reason} = reason), do: reason
  defp runtime_unavailable(reason), do: {:runtime_unavailable, reason}
end
