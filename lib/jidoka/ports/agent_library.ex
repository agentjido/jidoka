defmodule Jidoka.Ports.AgentLibrary do
  @moduledoc "The outbound port for stored Agent definitions."

  alias Jidoka.AgentSpec

  @callback list() :: {:ok, [AgentSpec.t()]} | {:error, term()}
end
