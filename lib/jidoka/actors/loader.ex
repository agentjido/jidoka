defmodule Jidoka.Actors.Loader do
  @moduledoc """
  Loads enabled Actor projections into the root Jidoka topology.

  Actor events are the durable product source. The `jidoka_actors` projection
  gives the loader its current desired state. Jido owns processes and runtime
  checkpoints.
  """

  alias Jido.Topology.Runtime
  alias Jidoka.Actors.{Lowerer, Store, StoredActor}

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

  @doc "Loads enabled Actor projections into one running topology."
  @spec load(keyword()) :: :ok | {:error, term()}
  def load(opts \\ []) do
    jido = Keyword.get(opts, :jido, Jidoka.Jido)
    topology_id = Keyword.get(opts, :topology_id, Jidoka.Topology.topology().name)
    timeout = Keyword.get(opts, :timeout, 60_000)
    on_step = Keyword.get(opts, :on_step)

    with :ok <- Runtime.await_ready(jido, topology_id, timeout),
         {:ok, actors} <- Store.enabled(),
         {:ok, prepared} <- prepare(actors),
         :ok <- validate_membership(prepared, jido, topology_id),
         :ok <- add_members(prepared, jido, topology_id, timeout, on_step),
         :ok <- activate_eager(prepared, jido, topology_id, timeout, on_step) do
      :ok
    end
  end

  defp prepare(actors) do
    Enum.reduce_while(actors, {:ok, []}, fn actor, {:ok, prepared} ->
      case actor |> StoredActor.document() |> Lowerer.lower() do
        {:ok, request} -> {:cont, {:ok, [{actor, request} | prepared]}}
        {:error, reason} -> {:halt, {:error, {:invalid_actor_projection, actor.id, reason}}}
      end
    end)
    |> case do
      {:ok, prepared} -> {:ok, Enum.reverse(prepared)}
      {:error, _reason} = error -> error
    end
  end

  defp add_members(prepared, jido, topology_id, timeout, on_step) do
    Enum.reduce_while(prepared, :ok, fn {actor, request}, :ok ->
      case ensure_member(actor, request, jido, topology_id, timeout, on_step) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp validate_membership(prepared, jido, topology_id) do
    desired = MapSet.new(prepared, fn {actor, _request} -> actor.id end)

    case Runtime.target(jido, topology_id) do
      %{definition: %{agents: agents}} ->
        unexpected =
          agents
          |> MapSet.new(& &1.key)
          |> MapSet.difference(desired)
          |> Enum.sort()

        if unexpected == [],
          do: :ok,
          else: {:error, {:runtime_members_without_actors, unexpected}}

      {:error, _reason} = error ->
        error
    end
  end

  defp ensure_member(actor, request, jido, topology_id, timeout, on_step) do
    case Runtime.target(jido, topology_id) do
      %{definition: %{agents: agents}} ->
        case Enum.find(agents, &(&1.key == actor.id)) do
          nil -> add_member(actor, request, jido, topology_id, timeout, on_step)
          entry -> matching_member(entry, actor, request)
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp add_member(actor, request, jido, topology_id, timeout, on_step) do
    with :ok <-
           Runtime.add_agent(jido, topology_id, actor.id, request.jido_definition,
             initial_state: request.initial_state,
             timeout: timeout
           ),
         :ok <- run_step(on_step, :after_target_update, actor.id),
         :ok <- Runtime.await_ready(jido, topology_id, timeout),
         do: run_step(on_step, :after_member_add, actor.id)
  end

  defp matching_member(entry, actor, request) do
    cond do
      entry.definition !== request.jido_definition ->
        {:error, {:actor_definition_conflict, actor.id}}

      entry.initial_state !== request.initial_state ->
        {:error, {:actor_initial_state_conflict, actor.id}}

      true ->
        :ok
    end
  end

  defp activate_eager(prepared, jido, topology_id, timeout, on_step) do
    Enum.reduce_while(prepared, :ok, fn
      {%StoredActor{activation: :lazy}, _request}, :ok ->
        {:cont, :ok}

      {%StoredActor{id: id, activation: :eager}, _request}, :ok ->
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
      other -> {:error, {:invalid_actor_loader_step_result, step, other}}
    end
  end
end
