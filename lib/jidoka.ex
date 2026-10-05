defmodule Jidoka do
  @moduledoc """
  The public API for the Jidoka agent server.
  """

  @doc "Creates one data-defined Agent in the Jidoka topology."
  @spec create_agent(map()) :: {:ok, Jidoka.AgentView.t()} | {:error, term()}
  def create_agent(attrs), do: Jidoka.AgentLibrary.create(attrs)

  @doc "Lists the Agent definitions in the Jidoka topology."
  @spec list_agents() :: {:ok, [Jidoka.AgentView.t()]} | {:error, term()}
  def list_agents, do: Jidoka.AgentLibrary.list()

  @doc "Returns one Agent view from the root topology."
  @spec get_agent(String.t()) :: {:ok, Jidoka.AgentView.t()} | {:error, term()}
  def get_agent(identity), do: Jidoka.AgentLibrary.get(identity)

  @doc "Returns the approved public Agent capabilities."
  @spec capabilities() :: map()
  def capabilities, do: Jidoka.AgentView.capabilities()

  @doc "Returns the root topology runtime status."
  @spec status() :: map() | {:error, term()}
  def status, do: Jidoka.AgentLibrary.status()

  @doc "Sends one Signal to a topology member."
  @spec call(String.t(), String.t(), map(), keyword()) ::
          Jido.AgentServer.signal_result() | {:error, term()}
  def call(identity, signal_type, input, opts \\ []),
    do: Jidoka.AgentLibrary.call(identity, signal_type, input, opts)

  @doc "Asks one data-defined AI Agent and waits for its answer."
  @spec ask(String.t(), String.t(), keyword()) :: {:ok, term()} | {:error, term()}
  def ask(identity, prompt, opts \\ []) when is_binary(prompt) and is_list(opts),
    do: call(identity, "agent.ask", %{"query" => prompt}, opts)
end
