defmodule Jidoka.AgentLoader do
  @moduledoc """
  Loads enabled Agent specifications into the root Jidoka topology.

  Lazy specifications become dormant topology members. Eager specifications
  are activated before this child finishes startup. The database specification
  remains the desired source; Jido owns the resulting processes and checkpoints.

  Startup fails if the persisted topology contains a member that has no enabled
  specification. Removal and replacement require a later topology lifecycle.
  """

  import Ecto.Query, only: [from: 2]

  alias Jido.Topology.Runtime
  alias Jidoka.{AgentDefinition, AgentSpec, Repo}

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

  @doc "Loads enabled Agent specifications into one running topology."
  @spec load(keyword()) :: :ok | {:error, term()}
  def load(opts \\ []) do
    jido = Keyword.get(opts, :jido, Jidoka.Jido)
    topology_id = Keyword.get(opts, :topology_id, Jidoka.Topology.topology().name)
    timeout = Keyword.get(opts, :timeout, 60_000)

    with :ok <- Runtime.await_ready(jido, topology_id, timeout),
         specs <- Repo.all(from spec in AgentSpec, where: spec.enabled, order_by: spec.id),
         {:ok, prepared} <- prepare(specs),
         :ok <- validate_membership(prepared, jido, topology_id),
         :ok <- add_members(prepared, jido, topology_id, timeout),
         :ok <- activate_eager(prepared, jido, topology_id, timeout) do
      :ok
    end
  end

  defp prepare(specs) do
    Enum.reduce_while(specs, {:ok, []}, fn spec, {:ok, prepared} ->
      case spec |> AgentSpec.document() |> AgentDefinition.new() do
        {:ok, request} -> {:cont, {:ok, [{spec, request} | prepared]}}
        {:error, reason} -> {:halt, {:error, {:invalid_agent_spec, spec.id, reason}}}
      end
    end)
    |> case do
      {:ok, prepared} -> {:ok, Enum.reverse(prepared)}
      {:error, _reason} = error -> error
    end
  end

  defp add_members(prepared, jido, topology_id, timeout) do
    Enum.reduce_while(prepared, :ok, fn {spec, request}, :ok ->
      case ensure_member(spec, request, jido, topology_id, timeout) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp validate_membership(prepared, jido, topology_id) do
    desired = MapSet.new(prepared, fn {spec, _request} -> spec.id end)

    case Runtime.target(jido, topology_id) do
      %{definition: %{agents: agents}} ->
        unexpected =
          agents
          |> MapSet.new(& &1.key)
          |> MapSet.difference(desired)
          |> Enum.sort()

        if unexpected == [],
          do: :ok,
          else: {:error, {:topology_members_without_specs, unexpected}}

      {:error, _reason} = error ->
        error
    end
  end

  defp ensure_member(spec, request, jido, topology_id, timeout) do
    case Runtime.target(jido, topology_id) do
      %{definition: %{agents: agents}} ->
        case Enum.find(agents, &(&1.key == spec.id)) do
          nil -> add_member(spec, request, jido, topology_id, timeout)
          entry -> matching_member(entry, spec, request)
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp add_member(spec, request, jido, topology_id, timeout) do
    with :ok <-
           Runtime.add_agent(jido, topology_id, spec.id, request.definition,
             initial_state: request.initial_state,
             timeout: timeout
           ),
         do: Runtime.await_ready(jido, topology_id, timeout)
  end

  defp matching_member(entry, spec, request) do
    if entry.definition === request.definition and entry.initial_state === request.initial_state,
      do: :ok,
      else: {:error, {:agent_spec_conflict, spec.id}}
  end

  defp activate_eager(prepared, jido, topology_id, timeout) do
    Enum.reduce_while(prepared, :ok, fn
      {%AgentSpec{activation: :lazy}, _request}, :ok ->
        {:cont, :ok}

      {%AgentSpec{id: id, activation: :eager}, _request}, :ok ->
        case activate(id, jido, topology_id, timeout) do
          :ok -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end
    end)
  end

  defp activate(id, jido, topology_id, timeout) do
    with :ok <- Runtime.activate(jido, topology_id, id),
         do: Runtime.await_ready(jido, topology_id, timeout)
  end
end
