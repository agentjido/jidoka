defmodule Jidoka do
  @moduledoc """
  The public API for the Jidoka agent server.
  """

  @doc "Creates one data-defined Agent in the Jidoka topology."
  @spec create_agent(map()) :: {:ok, map()} | {:error, term()}
  def create_agent(attrs), do: Jidoka.AgentLibrary.create(attrs)

  @doc "Lists the Agent definitions in the Jidoka topology."
  @spec list_agents() :: {:ok, [map()]} | {:error, term()}
  def list_agents, do: Jidoka.AgentLibrary.list()

  @doc "Returns one stored Agent definition."
  @spec get_agent(String.t()) :: {:ok, map()} | {:error, term()}
  def get_agent(identity), do: Jidoka.AgentLibrary.get(identity)

  @doc "Returns the approved public Agent capabilities."
  @spec capabilities() :: map()
  def capabilities, do: Jidoka.Capabilities.public()

  @doc "Returns the root topology runtime status."
  @spec status() :: map() | {:error, term()}
  def status, do: Jidoka.AgentLibrary.status()

  @doc "Sends one Signal to a topology member."
  @spec call(String.t(), String.t(), map(), keyword()) ::
          Jido.AgentServer.signal_result() | {:error, term()}
  def call(identity, signal_type, input, opts \\ []),
    do: Jidoka.AgentLibrary.call(identity, signal_type, input, opts)
end
