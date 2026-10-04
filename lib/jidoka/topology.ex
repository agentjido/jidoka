defmodule Jidoka.Topology do
  @moduledoc """
  The root topology for Jidoka.

  The generated Topology runtime starts an idle Controller without any
  compiled Agent definitions. All members are data-defined.
  """

  use Jido.Topology, name: "jidoka_topology"

  @instance_id "jidoka"

  topology do
  end

  @doc "Returns the stable identity of the one Jidoka topology instance."
  @spec instance_id() :: String.t()
  def instance_id, do: @instance_id
end
