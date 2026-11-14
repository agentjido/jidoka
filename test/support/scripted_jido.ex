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
