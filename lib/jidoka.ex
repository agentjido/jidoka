defmodule Jidoka do
  @moduledoc """
  The transport-neutral public API for the fixed Jidoka topology.

  Jidoka selects one trusted topology member. The selected Agent owns Signal
  routing and Action selection.
  """

  @doc "Returns the fixed member identities declared by the topology."
  @spec identities() :: [atom()]
  def identities, do: Jidoka.Topology.member_identities()

  @doc "Resolves an external identity without creating an atom."
  @spec resolve_identity(String.t()) :: {:ok, atom()} | {:error, :agent_not_found}
  def resolve_identity(external_id) when is_binary(external_id) do
    Enum.find_value(identities(), {:error, :agent_not_found}, fn identity ->
      if Atom.to_string(identity) == external_id, do: {:ok, identity}, else: false
    end)
  end

  def resolve_identity(_external_id), do: {:error, :agent_not_found}

  @doc "Sends one Signal to a selected fixed member."
  @spec call(atom(), String.t(), map(), keyword()) ::
          Jido.AgentServer.signal_result()
          | {:error, :agent_not_found | :agent_not_ready | :topology_not_running | :invalid_call}
  def call(identity, signal_type, input, opts \\ [])

  def call(identity, signal_type, input, opts)
      when is_atom(identity) and is_binary(signal_type) and is_map(input) and is_list(opts) do
    with {:ok, server} <- member_process(identity),
         {:ok, signal} <- Jido.Signal.new(signal_type, input, source: "/jidoka") do
      Jido.AgentServer.call(server, signal, opts)
    end
  end

  def call(_identity, _signal_type, _input, _opts), do: {:error, :invalid_call}

  @doc "Returns the current Controller status."
  @spec topology_status() :: map() | {:error, :topology_not_running}
  def topology_status do
    case Jidoka.Topology.controller() do
      controller when is_pid(controller) -> Jido.Topology.Controller.status(controller)
      nil -> {:error, :topology_not_running}
    end
  end

  @doc "Waits until the fixed topology is ready."
  @spec await_ready(timeout()) :: :ok | {:error, term()}
  def await_ready(timeout \\ 60_000) do
    case Jidoka.Topology.controller() do
      controller when is_pid(controller) ->
        Jido.Topology.Controller.await_ready(controller, timeout)

      nil ->
        {:error, :topology_not_running}
    end
  end

  defp member_process(identity) do
    if identity in identities() do
      case Jidoka.Topology.controller() do
        controller when is_pid(controller) ->
          case Jido.Topology.Controller.whereis_agent(controller, identity) do
            server when is_pid(server) -> {:ok, server}
            nil -> {:error, :agent_not_ready}
          end

        nil ->
          {:error, :topology_not_running}
      end
    else
      {:error, :agent_not_found}
    end
  end
end
