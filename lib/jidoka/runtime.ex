defmodule Jidoka.Runtime do
  @moduledoc """
  Owns Jidoka topology membership, activation, calls, and live inspection.

  This module is a stateless boundary over the Jido runtime. It accepts only
  derived Actor values. It does not read Actor persistence.
  """

  alias Jido.{Agent, AgentServer, Signal}
  alias Jido.Topology.Runtime, as: JidoRuntime
  alias Jidoka.Actors.DerivedActor

  @default_timeout 60_000

  @type observation :: %{
          required(:lifecycle) => :absent | :dormant | :hibernated | :running | :unavailable,
          required(:materialized) => boolean(),
          required(:running) => boolean(),
          required(:state) => map() | nil,
          required(:error) => term() | nil
        }

  @doc "Reconciles one complete set of enabled Actors with the accepted target."
  @spec reconcile([DerivedActor.t()], keyword()) :: :ok | {:error, term()}
  def reconcile(actors, opts) do
    with {:ok, actors} <- validate_actor_set(actors),
         {:ok, config} <- config(opts),
         :ok <- await_ready(config),
         {:ok, target} <- target(config),
         {:ok, {missing, unexpected}} <- preflight_target(target, actors),
         :ok <- remove_unexpected(unexpected, actors, config),
         :ok <- add_missing(missing, actors, config),
         :ok <- activate_eager(actors, config),
         do: await_ready(config)
  end

  @doc "Returns current materialization, process, state, and error data for one Actor."
  @spec observe(DerivedActor.t(), keyword()) :: observation() | {:error, term()}
  def observe(actor, opts) do
    with :ok <- DerivedActor.validate(actor),
         {:ok, config} <- config(opts) do
      observe_valid(actor, config)
    end
  end

  @doc "Calls one enabled Actor only when its accepted target entry is exact."
  @spec call(DerivedActor.t(), Signal.t(), keyword()) :: term()
  def call(actor, signal, opts) do
    with :ok <- DerivedActor.validate(actor),
         :ok <- enabled_for_call(actor),
         :ok <- trusted_signal(signal),
         {:ok, config} <- config(opts),
         {:ok, target} <- target(config),
         :ok <- exact_target_member(target, actor),
         do: dispatch(actor, signal, config)
  end

  @doc "Hibernates one enabled Actor only when its accepted target entry is exact."
  @spec hibernate(DerivedActor.t(), keyword()) :: :ok | {:error, term()}
  def hibernate(actor, opts) do
    with :ok <- DerivedActor.validate(actor),
         :ok <- enabled_for_lifecycle(actor),
         {:ok, config} <- config(opts),
         {:ok, target} <- target(config),
         :ok <- exact_target_member(target, actor),
         do:
           runtime_result(fn ->
             JidoRuntime.hibernate(
               config.jido,
               config.topology_id,
               actor.id,
               timeout: config.timeout
             )
           end)
  end

  @doc "Thaws one enabled Actor only when its accepted target entry is exact."
  @spec thaw(DerivedActor.t(), keyword()) :: :ok | {:error, term()}
  def thaw(actor, opts) do
    with :ok <- DerivedActor.validate(actor),
         :ok <- enabled_for_lifecycle(actor),
         {:ok, config} <- config(opts),
         {:ok, target} <- target(config),
         :ok <- exact_target_member(target, actor),
         do:
           runtime_result(fn ->
             JidoRuntime.thaw(
               config.jido,
               config.topology_id,
               actor.id,
               timeout: config.timeout
             )
           end)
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
         :ok <- run_step(config, :before_definition_prepare, candidate.id),
         :ok <-
           runtime_result(fn ->
             JidoRuntime.prepare_agent_definition(
               config.jido,
               config.topology_id,
               candidate.id,
               source.jido_definition,
               candidate.jido_definition,
               policy,
               initial_state: candidate.initial_state,
               timeout: config.timeout
             )
           end),
         do: run_step(config, :after_definition_prepare, candidate.id)
  end

  @doc "Returns the JSON-safe public root topology status."
  @spec status(keyword()) :: map() | {:error, term()}
  def status(opts) do
    with {:ok, config} <- config(opts),
         status when is_map(status) <-
           runtime_result(fn -> JidoRuntime.status(config.jido, config.topology_id) end),
         do: public_status(status)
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
      allowed = [:jido, :topology_id, :timeout, :on_step, :context]
      unknown = Keyword.keys(opts) -- allowed
      timeout = Keyword.get(opts, :timeout, @default_timeout)
      on_step = Keyword.get(opts, :on_step)

      cond do
        unknown != [] ->
          unavailable({:invalid_runtime_options, Enum.sort(unknown)})

        timeout != :infinity and (not is_integer(timeout) or timeout <= 0) ->
          unavailable({:invalid_runtime_timeout, timeout})

        not is_nil(on_step) and not is_function(on_step, 2) ->
          unavailable(:invalid_runtime_step_callback)

        true ->
          {:ok,
           %{
             jido: Keyword.get(opts, :jido, Jidoka.Jido),
             topology_id: Keyword.get(opts, :topology_id, Jidoka.Topology.topology().name),
             timeout: timeout,
             on_step: on_step,
             call_opts: Keyword.take(opts, [:timeout, :context])
           }}
      end
    else
      unavailable(:invalid_runtime_options)
    end
  end

  defp config(_opts), do: unavailable(:invalid_runtime_options)

  defp preflight_target(%{definition: %{agents: entries}}, actors) when is_list(entries) do
    desired_ids = MapSet.new(actors, & &1.id)

    unexpected =
      entries
      |> Enum.map(& &1.key)
      |> MapSet.new()
      |> MapSet.difference(desired_ids)
      |> Enum.sort()

    entries_by_id =
      Enum.reduce(entries, %{}, fn entry, by_id -> Map.put_new(by_id, entry.key, entry) end)

    with {:ok, missing} <- preflight_expected(actors, entries_by_id, []) do
      {:ok, {missing, unexpected}}
    end
  end

  defp preflight_target(target, _actors),
    do: unavailable({:invalid_runtime_target, target})

  defp preflight_expected([], _entries_by_id, missing), do: {:ok, Enum.reverse(missing)}

  defp preflight_expected([actor | actors], entries_by_id, missing) do
    case Map.fetch(entries_by_id, actor.id) do
      :error ->
        preflight_expected(actors, entries_by_id, [actor | missing])

      {:ok, entry} ->
        case matching_member(entry, actor) do
          :ok -> preflight_expected(actors, entries_by_id, missing)
          {:error, _reason} = error -> error
        end
    end
  end

  defp exact_target_member(%{definition: %{agents: entries}}, actor) when is_list(entries) do
    case Enum.find(entries, &(&1.key == actor.id)) do
      nil -> {:error, {:actor_pending, actor.id}}
      entry -> matching_member(entry, actor)
    end
  end

  defp exact_target_member(target, _actor),
    do: unavailable({:invalid_runtime_target, target})

  defp matching_member(entry, actor) do
    cond do
      entry.definition !== actor.jido_definition ->
        {:error, {:actor_definition_conflict, actor.id}}

      entry.initial_state !== actor.initial_state ->
        {:error, {:actor_initial_state_conflict, actor.id}}

      true ->
        :ok
    end
  end

  defp add_missing(missing, actors, config) do
    Enum.reduce_while(missing, :ok, fn actor, :ok ->
      case add_member(actor, actors, config) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp remove_unexpected(unexpected, actors, config) do
    Enum.reduce_while(unexpected, :ok, fn id, :ok ->
      case remove_member(id, actors, config) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp remove_member(id, actors, config) do
    with :ok <- run_step(config, :before_member_remove, id) do
      result =
        runtime_result(fn ->
          JidoRuntime.remove_agent(
            config.jido,
            config.topology_id,
            id,
            timeout: config.timeout
          )
        end)

      case result do
        :ok -> finish_member_remove(id, config)
        {:error, _reason} = error -> accept_concurrent_remove(id, actors, config, error)
      end
    end
  end

  defp accept_concurrent_remove(id, actors, config, original_error) do
    with {:ok, accepted} <- target(config),
         {:ok, {_missing, unexpected}} <- preflight_target(accepted, actors) do
      if id in unexpected, do: original_error, else: finish_member_remove(id, config)
    else
      {:error, _reason} -> original_error
    end
  end

  defp finish_member_remove(id, config) do
    with :ok <- run_step(config, :after_target_update, id),
         :ok <- await_ready(config),
         do: run_step(config, :after_member_remove, id)
  end

  defp add_member(actor, actors, config) do
    with :ok <- run_step(config, :before_member_add, actor.id) do
      result =
        runtime_result(fn ->
          JidoRuntime.add_agent(
            config.jido,
            config.topology_id,
            actor.id,
            actor.jido_definition,
            initial_state: actor.initial_state,
            timeout: config.timeout
          )
        end)

      case result do
        :ok -> finish_member_add(actor, config)
        {:error, _reason} = error -> accept_concurrent_add(actor, actors, config, error)
      end
    end
  end

  defp accept_concurrent_add(actor, actors, config, original_error) do
    with {:ok, accepted} <- target(config),
         {:ok, {missing, _unexpected}} <- preflight_target(accepted, actors) do
      if Enum.any?(missing, &(&1.id == actor.id)),
        do: original_error,
        else: finish_member_add(actor, config)
    else
      {:error, reason}
      when elem(reason, 0) in [
             :actor_definition_conflict,
             :actor_initial_state_conflict,
             :runtime_members_without_actors
           ] ->
        {:error, reason}

      {:error, _reason} ->
        original_error
    end
  end

  defp finish_member_add(actor, config) do
    with :ok <- run_step(config, :after_target_update, actor.id),
         :ok <- await_ready(config),
         do: run_step(config, :after_member_add, actor.id)
  end

  defp activate_eager(actors, config) do
    Enum.reduce_while(actors, :ok, fn
      %DerivedActor{activation: :lazy}, :ok ->
        {:cont, :ok}

      %DerivedActor{id: id, activation: :eager}, :ok ->
        case activate(id, config) do
          :ok -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end
    end)
  end

  defp activate(id, config) do
    with :ok <- run_step(config, :before_activation, id),
         :ok <-
           runtime_result(fn ->
             JidoRuntime.activate(config.jido, config.topology_id, id)
           end),
         do: await_ready(config)
  end

  defp observe_valid(actor, config) do
    case target(config) do
      {:ok, target} -> observe_target(actor, target, config)
      {:error, reason} -> observation(:unavailable, false, false, nil, reason)
    end
  end

  defp observe_target(actor, %{definition: %{agents: entries}}, config)
       when is_list(entries) do
    case Enum.find(entries, &(&1.key == actor.id)) do
      nil ->
        observation(:absent, false, false, nil, nil)

      entry ->
        case matching_member(entry, actor) do
          :ok -> observe_exact_member(actor, config)
          {:error, reason} -> observation(:unavailable, true, false, nil, reason)
        end
    end
  end

  defp observe_target(_actor, target, _config),
    do:
      observation(
        :unavailable,
        false,
        false,
        nil,
        runtime_unavailable({:invalid_runtime_target, target})
      )

  defp observe_exact_member(actor, config) do
    case runtime_result(fn -> JidoRuntime.status(config.jido, config.topology_id) end) do
      status when is_map(status) -> observe_member(actor, config, status)
      {:error, reason} -> observation(:unavailable, true, false, nil, reason)
    end
  end

  defp observe_member(actor, config, status) do
    error = status_error(status, actor.id)

    case member_lifecycle(status, actor.id) do
      :dormant -> observation(:dormant, true, false, nil, error)
      :hibernated -> observation(:hibernated, true, false, nil, error)
      :running -> observe_process(actor, config, error)
      :unavailable -> observation(:unavailable, true, false, nil, error || unavailable_member())
    end
  end

  defp member_lifecycle(%{member_statuses: statuses}, id) when is_map(statuses) do
    case Map.get(statuses, "agent/" <> id) do
      :dormant -> :dormant
      :hibernated -> :hibernated
      :ready -> :running
      _status -> :unavailable
    end
  end

  defp member_lifecycle(_status, _id), do: :unavailable

  defp observe_process(actor, config, status_error) do
    case runtime_value(fn ->
           JidoRuntime.whereis_member(config.jido, config.topology_id, actor.id)
         end) do
      {:ok, nil} ->
        observation(:unavailable, true, false, nil, status_error || unavailable_member())

      {:ok, pid} when is_pid(pid) ->
        case runtime_value(fn -> AgentServer.agent(pid, config.timeout) end) do
          {:ok, %Agent{state: %{data: state}}} when is_map(state) and not is_struct(state) ->
            observation(:running, true, true, state, status_error)

          {:ok, value} ->
            observation(
              :unavailable,
              true,
              true,
              nil,
              runtime_unavailable({:invalid_live_actor, value})
            )

          {:error, reason} ->
            observation(:unavailable, true, false, nil, reason)
        end

      {:ok, value} ->
        observation(
          :unavailable,
          true,
          false,
          nil,
          runtime_unavailable({:invalid_member_reference, value})
        )

      {:error, reason} ->
        observation(:unavailable, true, false, nil, reason)
    end
  end

  defp unavailable_member, do: runtime_unavailable(:member_unavailable)

  defp status_error(%{restore_error: reason}, _id) when not is_nil(reason),
    do: runtime_unavailable(reason)

  defp status_error(%{errors: errors}, id) when is_map(errors) do
    case Map.fetch(errors, "agent/" <> id) do
      {:ok, reason} -> runtime_unavailable(reason)
      :error -> nil
    end
  end

  defp status_error(_status, _id), do: nil

  defp dispatch(actor, signal, config) do
    runtime_result(fn ->
      JidoRuntime.call(
        config.jido,
        config.topology_id,
        actor.id,
        signal,
        config.call_opts
      )
    end)
  end

  defp enabled_for_call(%DerivedActor{enabled: true}), do: :ok
  defp enabled_for_call(%DerivedActor{id: id}), do: {:error, {:actor_pending, id}}

  defp enabled_for_lifecycle(%DerivedActor{enabled: true}), do: :ok
  defp enabled_for_lifecycle(%DerivedActor{}), do: {:error, :actor_must_be_enabled}

  defp trusted_signal(%Signal{}), do: :ok
  defp trusted_signal(_signal), do: unavailable(:invalid_signal)

  defp definition_identity(%DerivedActor{id: id}, %DerivedActor{id: id}), do: :ok

  defp definition_identity(_source, _candidate),
    do: {:error, :actor_identity_mismatch}

  defp definition_policy(policy) when policy in [:preserve, :reset], do: :ok

  defp definition_policy(policy),
    do: {:error, {:unsupported_actor_state_policy, policy}}

  defp target(config) do
    case runtime_result(fn -> JidoRuntime.target(config.jido, config.topology_id) end) do
      {:error, _reason} = error -> error
      target -> {:ok, target}
    end
  end

  defp await_ready(config) do
    runtime_result(fn ->
      JidoRuntime.await_ready(config.jido, config.topology_id, config.timeout)
    end)
  end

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

  defp runtime_result(operation) do
    case operation.() do
      {:error, reason} -> unavailable(reason)
      result -> result
    end
  rescue
    exception -> unavailable(exception)
  catch
    :exit, reason -> unavailable(reason)
    kind, reason -> unavailable({kind, reason})
  end

  defp runtime_value(operation) do
    runtime_result(fn -> {:ok, operation.()} end)
  end

  defp observation(lifecycle, materialized, running, state, error) do
    %{
      lifecycle: lifecycle,
      materialized: materialized,
      running: running,
      state: state,
      error: error
    }
  end

  defp public_status(status) do
    %{
      "status" => Atom.to_string(status.status),
      "ready" => status.status == :ready,
      "activation" => Atom.to_string(status.activation),
      "actors" => status.agents,
      "active_members" => status.active_members,
      "dormant_members" => status.dormant_members,
      "hibernated_members" => Map.get(status, :hibernated_members, 0),
      "target_revision" => status.target_revision,
      "last_error" => public_status_error(status)
    }
  end

  defp public_status_error(%{restore_error: reason}) when not is_nil(reason),
    do: %{"code" => error_code(reason)}

  defp public_status_error(%{errors: errors}) when is_map(errors) and map_size(errors) > 0,
    do: %{"code" => "member_unavailable"}

  defp public_status_error(_status), do: nil

  defp error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_code({code, _details}) when is_atom(code), do: Atom.to_string(code)
  defp error_code(_reason), do: "unavailable"

  defp unavailable(reason), do: {:error, runtime_unavailable(reason)}
  defp runtime_unavailable(reason), do: {:runtime_unavailable, reason}
end
