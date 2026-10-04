defmodule Jidoka do
  @moduledoc """
  The public API for the Jidoka agent server.
  """

  alias Jido.Topology.Runtime
  alias Jidoka.Agents.Assistant

  @assistant_timeout 120_000

  @doc "Creates one data-defined Agent in the Jidoka topology."
  @spec create_agent(map()) :: {:ok, Jidoka.AgentView.t()} | {:error, term()}
  def create_agent(attrs), do: Jidoka.AgentLibrary.create(attrs)

  @doc "Lists the Agent definitions in the Jidoka topology."
  @spec list_agents() :: {:ok, [Jidoka.AgentView.t()]} | {:error, term()}
  def list_agents, do: Jidoka.AgentLibrary.list()

  @doc "Returns one stored Agent definition."
  @spec get_agent(String.t()) :: {:ok, Jidoka.AgentView.t()} | {:error, term()}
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

  @doc "Asks the static Jidoka AI Assistant and waits for its answer."
  @spec ask(String.t(), keyword()) :: {:ok, term()} | {:error, term()}
  def ask(prompt, opts \\ []) when is_binary(prompt) and is_list(opts) do
    timeout = Keyword.get(opts, :timeout, @assistant_timeout)
    opts = Keyword.put_new(opts, :timeout, timeout)

    with :ok <- Runtime.activate(Jidoka.Jido, Jidoka.Topology.instance_id(), :assistant),
         :ok <- Runtime.await_ready(Jidoka.Jido, Jidoka.Topology.instance_id(), timeout),
         server when is_pid(server) <-
           Runtime.whereis_member(Jidoka.Jido, Jidoka.Topology.instance_id(), :assistant) do
      Assistant.ask_sync(server, prompt, opts)
    else
      nil -> {:error, :assistant_unavailable}
      {:error, _reason} = error -> error
    end
  end
end
