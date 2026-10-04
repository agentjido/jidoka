defmodule Jidoka.Topology do
  @moduledoc """
  The one fixed Jidoka topology definition.

  Its Controller owns member lifecycle. `Jidoka.Topology.Director` owns
  topology policy in a separate AgentServer.
  """

  use Jido.Topology, name: "jidoka_topology"

  @instance_id "jidoka"

  topology do
    agents do
      agent :alice, Jidoka.Topology.Member do
        initial_state(%{display_name: "Alice"})
      end

      agent :bob, Jidoka.Topology.Member do
        initial_state(%{display_name: "Bob"})
      end

      agent :charlie, Jidoka.Topology.Member do
        initial_state(%{display_name: "Charlie"})
      end
    end
  end

  @doc "Returns the stable identity of the one Jidoka topology instance."
  @spec instance_id() :: String.t()
  def instance_id, do: @instance_id

  @doc "Returns the fixed topology instance."
  @spec instance() :: Jido.Topology.Instance.t()
  def instance, do: new!(id: @instance_id)

  @doc "Returns the trusted member identities declared by this topology."
  @spec member_identities() :: [atom()]
  def member_identities do
    __topology_config__().agents
    |> Enum.map(& &1.key)
    |> Enum.sort()
  end

  @doc "Returns the running Topology Controller or nil."
  @spec controller() :: pid() | nil
  def controller do
    Jido.Topology.Controller.whereis(Jidoka.Jido, @instance_id)
  end
end
