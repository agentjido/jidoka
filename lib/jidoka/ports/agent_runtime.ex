defmodule Jidoka.Ports.AgentRuntime do
  @moduledoc "The outbound port for live Agent processes."

  alias Jidoka.{AgentResult, AgentSpec}

  @callback start(AgentSpec.t()) :: {:ok, pid()} | {:error, term()}
  @callback stop(atom()) :: :ok | {:error, term()}
  @callback resolve(atom()) :: {:ok, pid()} | {:error, term()}
  @callback invoke(atom(), String.t(), map(), keyword()) ::
              {:ok, AgentResult.t()} | {:error, term()}
end
