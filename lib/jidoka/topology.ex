defmodule Jidoka.Topology do
  @moduledoc """
  The root topology for Jidoka.

  The generated Topology runtime starts an idle Controller. Its static AI
  Assistant remains dormant until the first request activates it.
  """

  use Jido.Topology, name: "jidoka_topology"

  @instance_id "jidoka"

  topology do
    agents do
      agent(:assistant, Jidoka.Agents.Assistant)
    end
  end

  @doc "Returns the stable identity of the one Jidoka topology instance."
  @spec instance_id() :: String.t()
  def instance_id, do: @instance_id
end
