defmodule Jidoka do
  @moduledoc """
  The public API for the Jidoka agent server.
  """

  @doc "Sends one Signal to a topology member."
  @spec call(atom(), String.t(), map(), keyword()) ::
          Jido.AgentServer.signal_result() | {:error, term()}
  def call(identity, signal_type, input, opts \\ []) do
    with {:ok, signal} <- Jido.Signal.new(signal_type, input, source: "/jidoka") do
      Jido.Topology.Runtime.call(
        Jidoka.Jido,
        Jidoka.Topology.instance_id(),
        identity,
        signal,
        opts
      )
    end
  end
end
