defmodule Jidoka do
  @moduledoc """
  The public API for the Jidoka agent server.
  """

  @doc "Creates one data-defined Agent in the Jidoka topology."
  @spec create_agent(map()) :: {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  def create_agent(attrs), do: Jidoka.Agents.create(attrs)

  @doc "Validates and saves one Agent definition without starting it."
  @spec save_agent(map()) :: {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  def save_agent(attrs), do: Jidoka.Agents.save(attrs)

  @doc "Turns one saved Agent definition into a runtime member."
  @spec start_agent(String.t()) :: {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  def start_agent(identity), do: Jidoka.Agents.start(identity)

  @doc "Lists the Agent definitions in the Jidoka topology."
  @spec list_agents() :: {:ok, [Jidoka.Agents.agent_view()]} | {:error, term()}
  def list_agents, do: Jidoka.Agents.list()

  @doc "Returns one Agent view from the root topology."
  @spec get_agent(String.t()) :: {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  def get_agent(identity), do: Jidoka.Agents.get(identity)

  @doc "Returns the Actions that product Agent definitions can select."
  @spec actions() :: [map()]
  def actions, do: Jidoka.Library.entries()

  @doc "Returns the root topology runtime status."
  @spec status() :: map() | {:error, term()}
  def status, do: Jidoka.Agents.status()

  @doc "Sends one Signal to a topology member."
  @spec call(String.t(), String.t(), map(), keyword()) ::
          Jido.AgentServer.signal_result() | {:error, term()}
  def call(identity, signal_type, input, opts \\ []),
    do: Jidoka.Agents.call(identity, signal_type, input, opts)

  @doc "Rebuilds the current Agent projection from the accepted event stream."
  @spec rebuild_agent_projection() ::
          {:ok, %{agents: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild_agent_projection, do: Jidoka.Agents.rebuild_projection()
end
