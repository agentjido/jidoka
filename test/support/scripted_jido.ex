defmodule JidokaTest.ScriptedJido do
  @moduledoc false

  alias Jido.Agent, as: JidoAgent
  alias Jido.Agent.Address, as: Ref
  alias Jido.AgentServer.Status

  def __jido_persistence__ do
    if Process.whereis(__MODULE__),
      do: Agent.get(__MODULE__, &Map.get(&1, :persistence)),
      else: nil
  end

  def agent_address(id), do: agent_address(id, [])

  def agent_address(id, opts) do
    result(
      :agent_ref,
      [id, opts],
      Ref.new(namespace: "jidoka/test/scripted", partition: opts[:partition], id: id)
    )
  end

  def resolve_agent(ref) do
    configured_or(:resolve, [ref], fn state ->
      case state |> Map.get(:active, %{}) |> Map.fetch(ref) do
        {:ok, {_agent, pid}} -> {:ok, pid}
        :error -> {:error, :not_found}
      end
    end)
  end

  def agent(ref, timeout) do
    configured_or(:agent, [ref, timeout], fn state ->
      case state |> Map.get(:active, %{}) |> Map.fetch(ref) do
        {:ok, {agent, _pid}} -> agent
        :error -> {:error, :not_found}
      end
    end)
  end

  def snapshot(ref, timeout), do: result(:snapshot, [ref, timeout], {:error, :not_found})
  def call(ref, signal, opts), do: result(:call, [ref, signal, opts], {:error, :not_configured})

  def submit(ref, signal, opts),
    do: result(:submit, [ref, signal, opts], {:error, :not_configured})

  def turn_result(ref, turn_id),
    do: result(:turn_result, [ref, turn_id], {:error, :not_found})

  def acknowledge_turn_result(ref, turn_id),
    do: result(:acknowledge_turn_result, [ref, turn_id], :ok)

  def cancel_turn(ref, turn_id, timeout),
    do: result(:cancel_turn, [ref, turn_id, timeout], :ok)

  def status(ref, timeout) do
    configured_or(:status, [ref, timeout], fn state ->
      case resolve_agent(ref) do
        {:ok, _pid} -> active_status(ref)
        {:error, :not_found} -> durable_status(state, ref)
        {:error, _reason} = error -> error
      end
    end)
  end

  def create_agent(ref, source, opts) do
    case Agent.get(__MODULE__, &Map.get(&1, :create_agent)) do
      callback when is_function(callback, 3) ->
        callback.(ref, source, opts)

      nil ->
        Agent.get_and_update(__MODULE__, fn state ->
          durable = Map.get(state, :durable, %{})

          if Map.has_key?(durable, ref) do
            {{:error, :conflict}, state}
          else
            value = {source, 0, 0, nil}
            {{:ok, ref}, Map.put(state, :durable, Map.put(durable, ref, value))}
          end
        end)
    end
  end

  def durable_agent(ref) do
    Agent.get(__MODULE__, fn state ->
      case state |> Map.get(:durable, %{}) |> Map.fetch(ref) do
        {:ok, {source, revision, agent_revision, turn}} ->
          {:ok, source, revision, agent_revision, turn}

        :error ->
          {:error, :not_found}
      end
    end)
  end

  def activate_agent(ref, opts) do
    configured_or(:activate_agent, [ref, opts], fn state ->
      case state |> Map.get(:durable, %{}) |> Map.fetch(ref) do
        {:ok, {source, _revision, _agent_revision, _turn}} ->
          pid = self()
          active = state |> Map.get(:active, %{}) |> Map.put(ref, {source, pid})
          Agent.update(__MODULE__, fn _current -> Map.put(state, :active, active) end)
          {:ok, pid}

        :error ->
          {:error, :not_found}
      end
    end)
  end

  def reconcile_agent(ref, opts),
    do: result(:reconcile_agent, [ref, opts], {:error, :reconciliation_not_required})

  def replace_agent(ref, candidate, opts) do
    configured_or(:replace_agent, [ref, candidate, opts], fn state ->
      case resolve_agent(ref) do
        {:ok, _pid} ->
          {:error, :agent_running}

        {:error, :not_found} ->
          replace_durable(state, ref, candidate, opts)

        {:error, _reason} = error ->
          error
      end
    end)
  end

  def start_agent(source, opts) do
    {:ok, address} =
      Ref.new(namespace: "jidoka/test/scripted", id: opts[:id], partition: opts[:partition])

    result(:start_agent, [address, source, opts], {:error, :not_configured})
  end

  def hibernate_agent(ref, opts), do: result(:hibernate, [ref, opts], :ok)

  def delete_agent(ref, opts) do
    configured_or(:delete_agent, [ref, opts], fn state ->
      durable = state |> Map.get(:durable, %{}) |> Map.delete(ref)
      active = state |> Map.get(:active, %{}) |> Map.delete(ref)
      Agent.update(__MODULE__, &(&1 |> Map.put(:durable, durable) |> Map.put(:active, active)))
      :ok
    end)
  end

  def stop_agent(id, opts) do
    {:ok, ref} = agent_address(id, partition: opts[:partition])

    value =
      configured_or(:stop_agent, [id, opts], fn _state ->
        result(:hibernate, [ref, opts], :ok)
      end)

    if value == :ok do
      Agent.update(__MODULE__, fn state ->
        state
        |> Map.update(:active, %{}, &Map.delete(&1, ref))
        |> Map.drop([:resolve, :agent, :list_agents])
      end)
    end

    value
  end

  def list_agents do
    configured_or(:list_agents, [], fn state ->
      state
      |> Map.get(:active, %{})
      |> Enum.map(fn {ref, {_agent, pid}} -> {ref.id, pid} end)
      |> Enum.sort()
    end)
  end

  def put(values), do: Agent.update(__MODULE__, &Map.merge(&1, values))

  def next(key, default) do
    Agent.get_and_update(__MODULE__, fn state ->
      case Map.get(state, key, []) do
        [value | rest] -> {value, Map.put(state, key, rest)}
        [] -> {default, state}
      end
    end)
  end

  def start_pool! do
    for name <- [__MODULE__] do
      initial = if name == __MODULE__, do: %{}, else: nil

      ExUnit.Callbacks.start_supervised!(%{
        id: name,
        start: {Agent, :start_link, [fn -> initial end, [name: name]]}
      })
    end

    :ok
  end

  defp result(key, args, default) do
    value = Agent.get(__MODULE__, &Map.get(&1, key, default))
    if is_function(value), do: apply(value, args), else: value
  end

  defp configured_or(key, args, fallback) do
    Agent.get(__MODULE__, fn state ->
      case Map.fetch(state, key) do
        {:ok, value} -> {:configured, value}
        :error -> {:fallback, state}
      end
    end)
    |> case do
      {:configured, value} when is_function(value) -> apply(value, args)
      {:configured, value} -> value
      {:fallback, state} -> fallback.(state)
    end
  end

  defp active_status(ref) do
    %Status{
      agent_address: ref,
      agent_activation_id: "scripted-activation",
      lifecycle: :alive,
      work_state: :idle,
      residency: :active,
      ready?: true,
      durability: :durable,
      agent_revision: 0,
      persistence_revision: 0,
      admission: :open,
      queue_depth: 0,
      effects: :none
    }
  end

  defp durable_status(state, ref) do
    case state |> Map.get(:durable, %{}) |> Map.fetch(ref) do
      {:ok, {_source, revision, agent_revision, turn}} ->
        Status.passivated(ref, agent_revision, revision, turn)

      :error ->
        {:error, :not_found}
    end
  end

  defp replace_durable(state, ref, candidate, opts) do
    durable = Map.get(state, :durable, %{})

    case Map.fetch(durable, ref) do
      {:ok, {source, revision, agent_revision, turn}} ->
        expected = Keyword.fetch!(opts, :expected)

        if JidoAgent.definition(source) == expected do
          {:ok, replacement} = JidoAgent.instantiate(candidate, id: ref.id)

          replacement =
            case Keyword.fetch!(opts, :state_policy) do
              :preserve -> %{replacement | state: source.state}
              :reset -> replacement
            end

          value = {replacement, revision + 1, agent_revision + 1, turn}

          Agent.update(__MODULE__, fn _current ->
            Map.put(state, :durable, Map.put(durable, ref, value))
          end)

          {:ok, ref}
        else
          {:error, :definition_conflict}
        end

      :error ->
        {:error, :not_found}
    end
  end
end
