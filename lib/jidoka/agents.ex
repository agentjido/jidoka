defmodule Jidoka.Agents do
  @moduledoc """
  The transport-neutral inbound boundary for the Jidoka Agent server.

  A transport adapter selects one Agent by stable identity and sends it a
  Signal. The selected Agent owns Signal routing and Action selection.
  """

  use GenServer

  alias Jidoka.{AgentContract, AgentSpec}

  @type state :: %{
          specs: %{atom() => AgentSpec.t()},
          contracts: %{atom() => AgentContract.t()},
          runtime: module()
        }

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Lists the contracts that inbound transport adapters can expose."
  @spec contracts() :: [AgentContract.t()]
  def contracts, do: GenServer.call(__MODULE__, :contracts)

  @doc "Sends one Signal directly to the selected Agent."
  @spec invoke(atom(), String.t(), map(), keyword()) ::
          {:ok, Jidoka.AgentResult.t()} | {:error, term()}
  def invoke(identity, signal_type, input, opts \\ []) do
    with {:ok, runtime} <- GenServer.call(__MODULE__, {:resolve, identity}) do
      runtime.invoke(identity, signal_type, input, opts)
    end
  end

  @doc "Resolves one external identifier without creating an atom."
  @spec resolve_identity(String.t()) :: {:ok, atom()} | {:error, :agent_not_found}
  def resolve_identity(external_id) when is_binary(external_id) do
    GenServer.call(__MODULE__, {:resolve_external, external_id})
  end

  def resolve_identity(_external_id), do: {:error, :agent_not_found}

  @doc "Lists the known Agents that have a live process."
  @spec live_agents() :: [{atom(), pid()}]
  def live_agents, do: GenServer.call(__MODULE__, :live_agents)

  @impl true
  def init(opts) do
    library =
      Keyword.get(opts, :library, Jidoka.Adapters.AgentLibrary.Memory)

    runtime =
      Keyword.get(opts, :runtime, Jidoka.Adapters.JidoRuntime)

    with {:ok, specs} <- library.list(),
         {:ok, specs_by_identity} <- index_specs(specs),
         {:ok, contracts} <- build_contracts(specs),
         :ok <- start_agents(specs, runtime) do
      {:ok, %{specs: specs_by_identity, contracts: contracts, runtime: runtime}}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def handle_call(:contracts, _from, state) do
    contracts = state.contracts |> Map.values() |> Enum.sort_by(& &1.external_id)
    {:reply, contracts, state}
  end

  def handle_call(:live_agents, _from, state) do
    live_agents =
      state.specs
      |> Map.keys()
      |> Enum.sort()
      |> Enum.flat_map(fn identity ->
        case state.runtime.resolve(identity) do
          {:ok, pid} -> [{identity, pid}]
          {:error, :not_found} -> []
        end
      end)

    {:reply, live_agents, state}
  end

  def handle_call({:resolve, identity}, _from, state) do
    result =
      if Map.has_key?(state.specs, identity),
        do: {:ok, state.runtime},
        else: {:error, :agent_not_found}

    {:reply, result, state}
  end

  def handle_call({:resolve_external, external_id}, _from, state) do
    result =
      Enum.find_value(state.contracts, {:error, :agent_not_found}, fn {identity, contract} ->
        if contract.external_id == external_id, do: {:ok, identity}, else: false
      end)

    {:reply, result, state}
  end

  defp index_specs(specs) do
    specs_by_identity = Map.new(specs, &{&1.identity, &1})

    if map_size(specs_by_identity) == length(specs),
      do: {:ok, specs_by_identity},
      else: {:error, :duplicate_agent_identity}
  end

  defp build_contracts(specs) do
    Enum.reduce_while(specs, {:ok, %{}}, fn spec, {:ok, contracts} ->
      case AgentContract.from_spec(spec) do
        {:ok, contract} ->
          {:cont, {:ok, Map.put(contracts, contract.identity, contract)}}

        {:error, _reason} = error ->
          {:halt, error}
      end
    end)
  end

  defp start_agents(specs, runtime) do
    Enum.reduce_while(specs, :ok, fn spec, :ok ->
      case runtime.start(spec) do
        {:ok, pid} when is_pid(pid) -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end
end
