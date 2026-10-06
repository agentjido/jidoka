defmodule Jidoka.Agents.Loader do
  @moduledoc """
  Loads enabled Agent projections into the root Jidoka topology.

  Agent events are the durable product source. The `jidoka_agents` projection
  gives the loader its current desired state. Jido owns processes and runtime
  checkpoints.
  """

  alias Jido.Topology.Runtime
  alias Jidoka.Agents.{Lowerer, Store, StoredAgent}

  @doc false
  def child_spec(opts) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start, [opts]},
      restart: :permanent,
      type: :worker
    }
  end

  @doc false
  def start(opts) do
    case load(opts) do
      :ok -> :ignore
      {:error, _reason} = error -> error
    end
  end

  @doc "Loads enabled Agent projections into one running topology."
  @spec load(keyword()) :: :ok | {:error, term()}
  def load(opts \\ []) do
    jido = Keyword.get(opts, :jido, Jidoka.Jido)
    topology_id = Keyword.get(opts, :topology_id, Jidoka.Topology.topology().name)
    timeout = Keyword.get(opts, :timeout, 60_000)
    on_step = Keyword.get(opts, :on_step)

    with :ok <- Runtime.await_ready(jido, topology_id, timeout),
         {:ok, agents} <- Store.enabled(),
         {:ok, prepared} <- prepare(agents),
         :ok <- validate_membership(prepared, jido, topology_id),
         :ok <- add_members(prepared, jido, topology_id, timeout, on_step),
         :ok <- activate_eager(prepared, jido, topology_id, timeout, on_step) do
      :ok
    end
  end

  defp prepare(agents) do
    Enum.reduce_while(agents, {:ok, []}, fn agent, {:ok, prepared} ->
      case agent |> StoredAgent.document() |> Lowerer.lower() do
        {:ok, request} -> {:cont, {:ok, [{agent, request} | prepared]}}
        {:error, reason} -> {:halt, {:error, {:invalid_agent_projection, agent.id, reason}}}
      end
    end)
    |> case do
      {:ok, prepared} -> {:ok, Enum.reverse(prepared)}
      {:error, _reason} = error -> error
    end
  end

  defp add_members(prepared, jido, topology_id, timeout, on_step) do
    Enum.reduce_while(prepared, :ok, fn {agent, request}, :ok ->
      case ensure_member(agent, request, jido, topology_id, timeout, on_step) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp validate_membership(prepared, jido, topology_id) do
    desired = MapSet.new(prepared, fn {agent, _request} -> agent.id end)

    case Runtime.target(jido, topology_id) do
      %{definition: %{agents: agents}} ->
        unexpected =
          agents
          |> MapSet.new(& &1.key)
          |> MapSet.difference(desired)
          |> Enum.sort()

        if unexpected == [],
          do: :ok,
          else: {:error, {:topology_members_without_definitions, unexpected}}

      {:error, _reason} = error ->
        error
    end
  end

  defp ensure_member(agent, request, jido, topology_id, timeout, on_step) do
    case Runtime.target(jido, topology_id) do
      %{definition: %{agents: agents}} ->
        case Enum.find(agents, &(&1.key == agent.id)) do
          nil -> add_member(agent, request, jido, topology_id, timeout, on_step)
          entry -> matching_member(entry, agent, request)
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp add_member(agent, request, jido, topology_id, timeout, on_step) do
    with :ok <-
           Runtime.add_agent(jido, topology_id, agent.id, request.jido_definition,
             initial_state: request.initial_state,
             timeout: timeout
           ),
         :ok <- run_step(on_step, :after_target_update, agent.id),
         :ok <- Runtime.await_ready(jido, topology_id, timeout),
         do: run_step(on_step, :after_member_add, agent.id)
  end

  defp matching_member(entry, agent, request) do
    cond do
      entry.definition !== request.jido_definition ->
        {:error, {:agent_definition_conflict, agent.id}}

      entry.initial_state !== request.initial_state ->
        {:error, {:agent_initial_state_conflict, agent.id}}

      true ->
        :ok
    end
  end

  defp activate_eager(prepared, jido, topology_id, timeout, on_step) do
    Enum.reduce_while(prepared, :ok, fn
      {%StoredAgent{activation: :lazy}, _request}, :ok ->
        {:cont, :ok}

      {%StoredAgent{id: id, activation: :eager}, _request}, :ok ->
        case activate(id, jido, topology_id, timeout, on_step) do
          :ok -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end
    end)
  end

  defp activate(id, jido, topology_id, timeout, on_step) do
    with :ok <- run_step(on_step, :before_activation, id),
         :ok <- Runtime.activate(jido, topology_id, id),
         do: Runtime.await_ready(jido, topology_id, timeout)
  end

  defp run_step(nil, _step, _id), do: :ok

  defp run_step(callback, step, id) when is_function(callback, 2) do
    case callback.(step, id) do
      :ok -> :ok
      {:error, _reason} = error -> error
      other -> {:error, {:invalid_loader_step_result, step, other}}
    end
  end
end
