defmodule JidokaTest.ScriptedJido do
  @moduledoc false

  alias Jido.Agent.Address, as: Ref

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

  def resolve_agent(ref), do: result(:resolve, [ref], {:error, :not_found})
  def agent(ref, timeout), do: result(:agent, [ref, timeout], {:error, :not_found})
  def snapshot(ref, timeout), do: result(:snapshot, [ref, timeout], {:error, :not_found})
  def call(ref, signal, opts), do: result(:call, [ref, signal, opts], {:error, :not_configured})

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

  def start_agent(source, opts) do
    {:ok, address} =
      Ref.new(namespace: "jidoka/test/scripted", id: opts[:id], partition: opts[:partition])

    result(:start_agent, [address, source, opts], {:error, :not_configured})
  end

  def hibernate_agent(ref, opts), do: result(:hibernate, [ref, opts], :ok)
  def list_agents, do: result(:list_agents, [], [])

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
end
